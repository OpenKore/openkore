param(
	[string[]] $Executables = @(),
	[string[]] $GuiExecutables = @(),
	[string[]] $PoseidonExecutables = @(),
	[int] $TimeoutSeconds = 45
)

$ErrorActionPreference = 'Stop'
if ($Executables.Count -eq 0 -and $PoseidonExecutables.Count -eq 0) {
	throw 'At least one executable must be specified via -Executables or -PoseidonExecutables.'
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$dllPath = Join-Path $repoRoot 'XSTools.dll'
$netRedirectPath = Join-Path $repoRoot 'NetRedirect.dll'
$failures = [System.Collections.Generic.List[string]]::new()
$results = [System.Collections.Generic.List[object]]::new()
$perlErrorPattern = '(?i)XSTools::(?:Load|Compile)Exception|Cannot load the XSTools library|XSTools\.dll is not found|Can.t locate .*? in \@INC|Can.t locate loadable object for module XSTools|Undefined subroutine|Compilation failed|BEGIN failed|Died at|Perl.*(?:panic|exception)|unable to load.*(?:dll|module)|(?:dll|module).*not found'

function Stop-ProcessTree {
	param(
		[Parameter(Mandatory = $true)]
		[System.Diagnostics.Process] $Process,
		[Parameter(Mandatory = $true)]
		[string] $Name
	)

	if ($Process.HasExited) { return }
	& taskkill.exe /PID $Process.Id /T /F 2>&1 | ForEach-Object { Write-Host $_ }
	if (-not $Process.WaitForExit(5000)) {
		try {
			$Process.Kill($true)
		} catch {
			Write-Warning "Process-tree termination failed for $Name; trying direct termination: $($_.Exception.Message)"
			try { $Process.Kill() } catch { Write-Warning "Direct termination failed for $Name`: $($_.Exception.Message)" }
		}
		[void] $Process.WaitForExit(5000)
	}
}

function Read-CapturedStream {
	param(
		[Parameter(Mandatory = $true)]
		$Task,
		[Parameter(Mandatory = $true)]
		[string] $Label
	)

	if ($Task.Wait(5000)) {
		try { return $Task.GetAwaiter().GetResult() } catch { return "<$Label capture failed: $($_.Exception.Message)>" }
	}
	return "<$Label capture did not close within 5 seconds>"
}

function Get-FreeTcpPort {
	$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
	$listener.Start()
	try {
		return ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
	} finally {
		$listener.Stop()
	}
}

function Start-LauncherProcess {
	param(
		[Parameter(Mandatory = $true)]
		[string] $FileName,
		[Parameter(Mandatory = $true)]
		[string] $Arguments
	)

	$processInfo = [System.Diagnostics.ProcessStartInfo]::new()
	$processInfo.FileName = $FileName
	$processInfo.Arguments = $Arguments
	$processInfo.WorkingDirectory = $repoRoot
	$processInfo.UseShellExecute = $false
	$processInfo.CreateNoWindow = $true
	$processInfo.RedirectStandardInput = $true
	$processInfo.RedirectStandardOutput = $true
	$processInfo.RedirectStandardError = $true
	$process = [System.Diagnostics.Process]::new()
	$process.StartInfo = $processInfo
	if (-not $process.Start()) {
		$process.Dispose()
		throw "Windows did not start $FileName"
	}
	$process.StandardInput.Close()
	return $process
}

function Invoke-LauncherSmokeTest {
	param(
		[Parameter(Mandatory = $true)]
		[string] $Name,
		[Parameter(Mandatory = $true)]
		[ValidateSet('Version', 'Poseidon')]
		[string] $Mode,
		[bool] $IsGui = $false
	)

	$exe = Join-Path $repoRoot $Name
	$started = $false
	$exitCode = $null
	$timedOut = $false
	$result = 'FAIL'
	$failureReason = ''
	$stdoutText = ''
	$stderrText = ''
	$process = $null

	Write-Host "`nTesting $Name from the distribution root: $exe"
	if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) {
		$failureReason = "Distributed XSTools.dll is missing: $dllPath"
	} elseif (-not (Test-Path -LiteralPath $netRedirectPath -PathType Leaf)) {
		$failureReason = "Distributed NetRedirect.dll is missing: $netRedirectPath"
	} elseif (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
		$failureReason = "Distributed launcher is missing: $exe"
	} else {
		try {
			if ($Mode -eq 'Poseidon') {
				$roPort = Get-FreeTcpPort
				do {
					$queryPort = Get-FreeTcpPort
				} while ($queryPort -eq $roPort)
				$launchArgs = "! src/Poseidon/poseidon.pl --server_type=Default --ragnarokserver_ip=127.0.0.1 --ragnarokserver_port=$roPort --queryserver_ip=127.0.0.1 --queryserver_port=$queryPort --debug=0"
			} else {
				$launchArgs = '--version'
			}

			$process = Start-LauncherProcess -FileName $exe -Arguments $launchArgs
			$started = $true
			$stdoutTask = $process.StandardOutput.ReadToEndAsync()
			$stderrTask = $process.StandardError.ReadToEndAsync()

			if ($Mode -eq 'Poseidon') {
				$connected = $false
				$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
				while ($stopwatch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
					if ($process.HasExited) {
						$exitCode = $process.ExitCode
						break
					}
					try {
						$tcp = [System.Net.Sockets.TcpClient]::new()
						try {
							$connectTask = $tcp.ConnectAsync([System.Net.IPAddress]::Loopback, $queryPort)
							if ($connectTask.Wait(200) -and $tcp.Connected) {
								$connected = $true
								break
							}
						} finally {
							$tcp.Dispose()
						}
					} catch {}
					Start-Sleep -Milliseconds 150
				}

				if ($connected) {
					Stop-ProcessTree -Process $process -Name $Name
					$exitCode = if ($process.HasExited) { $process.ExitCode } else { 0 }
				} elseif (-not $process.HasExited) {
					$timedOut = $true
					$failureReason = "Poseidon query server did not listen on 127.0.0.1:$queryPort within $TimeoutSeconds seconds"
					Write-Host "$Name timed out; terminating its process tree."
					Stop-ProcessTree -Process $process -Name $Name
				} else {
					$failureReason = "Process exited early with code $exitCode before Poseidon query server became reachable"
				}
			} else {
				if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
					$timedOut = $true
					$failureReason = "Process did not exit within $TimeoutSeconds seconds"
					Write-Host "$Name timed out; terminating its process tree."
					Stop-ProcessTree -Process $process -Name $Name
				}
				if ($process.HasExited) {
					$exitCode = $process.ExitCode
				}
			}

			$stdoutText = Read-CapturedStream -Task $stdoutTask -Label 'stdout'
			$stderrText = Read-CapturedStream -Task $stderrTask -Label 'stderr'
			$combined = $stdoutText + "`n" + $stderrText

			if (-not $failureReason -and $combined -match $perlErrorPattern) {
				$failureReason = 'Perl/XSTools or native DLL initialization error was reported'
			} elseif ($Mode -eq 'Version' -and -not $failureReason -and $exitCode -ne 0) {
				$failureReason = "Process exited with code $exitCode"
			} elseif ($Mode -eq 'Version' -and -not $failureReason -and -not $IsGui -and $combined -notmatch '(?im)^\*\*\*\s+OpenKore\s+.+\*\*\*') {
				$failureReason = 'Successful exit did not include the expected OpenKore version banner'
			} elseif (-not $failureReason) {
				$result = 'PASS'
			}
		} catch {
			$failureReason = $_.Exception.Message
		} finally {
			if ($process) {
				if (-not $process.HasExited) {
					Stop-ProcessTree -Process $process -Name $Name
				}
				$process.Dispose()
			}
		}
	}

	if ($failureReason) {
		$failures.Add("$Name`: $failureReason")
	}
	Write-Host "Started: $started; Exit code: $exitCode; Timeout: $timedOut; Result: $result"
	Write-Host "stdout:`n$stdoutText"
	Write-Host "stderr:`n$stderrText"
	if ($IsGui) {
		Write-Host "$Name uses the Windows GUI subsystem. Its startup assertion is a bounded --version exit with code 0 and no Perl/DLL error; redirected output may be unavailable for GUI applications."
	}
	$results.Add([pscustomobject]@{
		Executable    = $Name
		Started       = $started
		ExitCode      = if ($null -eq $exitCode) { '—' } else { $exitCode }
		Timeout       = $timedOut
		Result        = $result
		FailureReason = if ($failureReason) { $failureReason } else { '—' }
	})
}

foreach ($name in $Executables) {
	Invoke-LauncherSmokeTest -Name $name -Mode 'Version' -IsGui ($GuiExecutables -contains $name)
}
foreach ($name in $PoseidonExecutables) {
	Invoke-LauncherSmokeTest -Name $name -Mode 'Poseidon'
}

$summary = $results | Format-Table -AutoSize | Out-String
Write-Host "`nLauncher smoke summary:`n$summary"
if ($env:GITHUB_STEP_SUMMARY) {
	$markdown = @(
		'### Windows launcher smoke tests'
		''
		'Launchers run from the repository distribution root with the checked-in `XSTools.dll` and `NetRedirect.dll`. GUI launchers are validated by their bounded `--version` exit and exposed diagnostics; Poseidon launchers are validated by verifying their query server listens on localhost.'
		''
		'| Executable | Started | Exit code | Timeout | Result | Failure reason |'
		'| --- | --- | ---: | --- | --- | --- |'
	)
	foreach ($row in $results) {
		$reason = ([string]$row.FailureReason) -replace '\|', '\|' -replace "`r?`n", ' '
		$markdown += "| $($row.Executable) | $($row.Started) | $($row.ExitCode) | $($row.Timeout) | $($row.Result) | $reason |"
	}
	$markdown | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY
}

if ($failures.Count -gt 0) {
	Write-Error ("Launcher smoke tests failed: " + ($failures -join '; '))
	exit 1
}
