param(
    [string]$IconPath = (Join-Path $PSScriptRoot 'openkore.ico')
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path

function Resolve-IconPath {
    param(
        [string]$IconPath,
        [Parameter(Mandatory = $true)]
        [string]$RepoRoot
    )

    if ([string]::IsNullOrWhiteSpace($IconPath)) {
        return $null
    }

    $candidates = [System.Collections.Generic.List[string]]::new()
    if ([IO.Path]::IsPathRooted($IconPath)) {
        [void]$candidates.Add($IconPath)
    } else {
        [void]$candidates.Add((Join-Path (Get-Location).Path $IconPath))
        [void]$candidates.Add((Join-Path $RepoRoot $IconPath))
        [void]$candidates.Add((Join-Path $PSScriptRoot $IconPath))
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return [IO.Path]::GetFullPath($candidate)
        }
    }

    throw "Icon file not found: $IconPath"
}

$resolvedIconPath = Resolve-IconPath -IconPath $IconPath -RepoRoot $repo

function Invoke-QuietProbe {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [string[]]$ArgumentList = @()
    )
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $global:LASTEXITCODE = 0
        $output = & $FilePath @ArgumentList 2>$null
        return [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output   = (@($output) -join "`n").Trim()
        }
    } finally {
        $ErrorActionPreference = $prevErrorAction
    }
}

function Invoke-StreamedCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [Parameter(Mandatory = $true)]
        [string]$FailureMessage
    )
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $global:LASTEXITCODE = 0
        & $FilePath @ArgumentList
        if ($LASTEXITCODE -ne 0) {
            throw $FailureMessage
        }
    } finally {
        $ErrorActionPreference = $prevErrorAction
    }
}

function Add-PerlCandidatesFromRoot {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { return }
    $Root = $Root.Trim('"')
    foreach ($rel in @('perl.exe', 'bin\perl.exe', 'perl\bin\perl.exe')) {
        $candidate = Join-Path $Root $rel
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            [void]$List.Add([IO.Path]::GetFullPath($candidate))
        }
    }
}

function Find-PerlExecutable {
    $candidates = [System.Collections.Generic.List[string]]::new()

    if ($env:OPENKORE_PERL) {
        Add-PerlCandidatesFromRoot -List $candidates -Root $env:OPENKORE_PERL
    }

    foreach ($cmd in @(Get-Command perl.exe -All -ErrorAction SilentlyContinue)) {
        if ($cmd.Source -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) {
            [void]$candidates.Add([IO.Path]::GetFullPath($cmd.Source))
        }
    }

    foreach ($regPath in @(
        'HKLM:\SOFTWARE\Perl',
        'HKLM:\SOFTWARE\WOW6432Node\Perl',
        'HKCU:\SOFTWARE\Perl'
    )) {
        if (Test-Path -LiteralPath $regPath) {
            $props = Get-ItemProperty -LiteralPath $regPath -ErrorAction SilentlyContinue
            if ($props) {
                foreach ($name in @('(default)', 'BinDir', 'InstallDir')) {
                    $val = $props.$name
                    if ($val -is [string]) { Add-PerlCandidatesFromRoot -List $candidates -Root $val }
                }
            }
        }
    }

    foreach ($uninstallRoot in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )) {
        foreach ($entry in @(Get-ItemProperty -Path $uninstallRoot -ErrorAction SilentlyContinue)) {
            if ($entry.DisplayName -and $entry.DisplayName -match 'Strawberry|Perl' -and $entry.InstallLocation) {
                Add-PerlCandidatesFromRoot -List $candidates -Root $entry.InstallLocation
            }
        }
    }

    $searchRoots = [System.Collections.Generic.List[string]]::new()
    foreach ($drive in @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' })) {
        foreach ($sub in @('Strawberry', 'StrawberryPerl', 'Perl')) {
            [void]$searchRoots.Add((Join-Path $drive.RootDirectory.FullName $sub))
        }
    }
    $programBases = [System.Collections.Generic.List[string]]::new()
    if ($env:ProgramFiles) { [void]$programBases.Add($env:ProgramFiles) }
    if (${env:ProgramFiles(x86)}) { [void]$programBases.Add(${env:ProgramFiles(x86)}) }
    if ($env:LOCALAPPDATA) { [void]$programBases.Add((Join-Path $env:LOCALAPPDATA 'Programs')) }
    foreach ($base in $programBases) {
        foreach ($sub in @('Strawberry', 'StrawberryPerl', 'Perl')) {
            [void]$searchRoots.Add((Join-Path $base $sub))
        }
    }
    foreach ($root in $searchRoots) {
        Add-PerlCandidatesFromRoot -List $candidates -Root $root
    }

    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $unique = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $candidates) {
        if ($seen.Add($c)) { [void]$unique.Add($c) }
    }

    if ($unique.Count -eq 0) {
        throw 'Perl executable not found. Install 32-bit Perl with PAR::Packer 1.064 or set OPENKORE_PERL.'
    }

    foreach ($candidate in $unique) {
        $archProbe = Invoke-QuietProbe -FilePath $candidate -ArgumentList @('-MConfig', '-e', 'exit($Config{ptrsize} == 4 ? 0 : 1)')
        if ($archProbe.ExitCode -eq 0) {
            $parProbe = Invoke-QuietProbe -FilePath $candidate -ArgumentList @('-MPAR::Packer', '-e', 'print $PAR::Packer::VERSION')
            if ($parProbe.ExitCode -eq 0 -and $parProbe.Output -eq '1.064') {
                return $candidate
            }
        }
    }

    return $unique[0]
}

function Find-LocalParPackerArchive {
    param([string]$PerlExe)

    $relArchive = 'authors\id\R\RS\RSCHUPP\PAR-Packer-1.064.tar.gz'
    $searchDirs = [System.Collections.Generic.List[string]]::new()

    $keepProbe = Invoke-QuietProbe -FilePath $PerlExe -ArgumentList @('-e', 'eval { require CPAN::Config; print $CPAN::Config->{keep_source_where} if defined $CPAN::Config->{keep_source_where}; }')
    if ($keepProbe.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($keepProbe.Output)) {
        [void]$searchDirs.Add($keepProbe.Output)
    }

    $prefixProbe = Invoke-QuietProbe -FilePath $PerlExe -ArgumentList @('-MConfig', '-e', 'print $Config{prefix}')
    if ($prefixProbe.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($prefixProbe.Output)) {
        $distRoot = Split-Path -Parent $prefixProbe.Output
        if ($distRoot) {
            [void]$searchDirs.Add((Join-Path $distRoot 'cpan\sources'))
        }
    }

    $perlBin = Split-Path -Parent $PerlExe
    $perlDir = Split-Path -Parent $perlBin
    if ($perlDir) {
        $distFromExe = Split-Path -Parent $perlDir
        if ($distFromExe) {
            [void]$searchDirs.Add((Join-Path $distFromExe 'cpan\sources'))
        }
    }

    if ($env:USERPROFILE) {
        [void]$searchDirs.Add((Join-Path $env:USERPROFILE '.cpan\sources'))
    }
    if ($env:HOME) {
        [void]$searchDirs.Add((Join-Path $env:HOME '.cpan\sources'))
    }

    foreach ($dir in $searchDirs) {
        $candidate = Join-Path $dir $relArchive
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }
    return $null
}

function Find-PerlLibrarySearchDirs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PerlExe,
        [string]$PerlBin,
        [string]$PerlDir,
        [string]$DistRoot
    )

    $candidates = [System.Collections.Generic.List[string]]::new()
    foreach ($dir in @(
        $(if ($DistRoot) { Join-Path $DistRoot 'c\bin' }),
        $(if ($PerlDir) { Join-Path $PerlDir 'c\bin' }),
        $PerlBin,
        $(if ($PerlDir) { Join-Path $PerlDir 'site\bin' })
    )) {
        if ($dir) { [void]$candidates.Add($dir) }
    }

    $libpthProbe = Invoke-QuietProbe -FilePath $PerlExe -ArgumentList @('-MConfig', '-e', 'print $Config{libpth} if defined $Config{libpth}')
    if ($libpthProbe.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($libpthProbe.Output)) {
        foreach ($entry in ($libpthProbe.Output -split '\s+')) {
            if ([string]::IsNullOrWhiteSpace($entry)) { continue }
            $trimmed = $entry.Trim('"')
            $parent = Split-Path -Parent $trimmed
            if ($parent) {
                [void]$candidates.Add((Join-Path $parent 'bin'))
            }
        }
    }

    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $dirs = [System.Collections.Generic.List[string]]::new()
    foreach ($dir in $candidates) {
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        $full = [IO.Path]::GetFullPath($dir)
        if ($seen.Add($full)) { [void]$dirs.Add($full) }
    }
    return ,$dirs
}

function Find-DllInSearchDirs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DllName,
        [Parameter(Mandatory = $true)]
        [System.Collections.Generic.List[string]]$SearchDirs
    )

    foreach ($dir in $SearchDirs) {
        $candidate = Join-Path $dir $DllName
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return [IO.Path]::GetFullPath($candidate)
        }
    }
    return $null
}

function Find-ObjdumpExecutable {
    param(
        [Parameter(Mandatory = $true)]
        [System.Collections.Generic.List[string]]$SearchDirs
    )

    foreach ($dir in $SearchDirs) {
        $candidate = Join-Path $dir 'objdump.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return [IO.Path]::GetFullPath($candidate)
        }
    }
    $cmd = Get-Command objdump.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) {
        return [IO.Path]::GetFullPath($cmd.Source)
    }
    return $null
}

function Get-PeImportedDllNames {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ObjdumpExe,
        [Parameter(Mandatory = $true)]
        [string]$BinaryPath
    )

    $probe = Invoke-QuietProbe -FilePath $ObjdumpExe -ArgumentList @('-p', $BinaryPath)
    if ($probe.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($probe.Output)) {
        return @()
    }
    $names = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($probe.Output -split "`r?`n")) {
        if ($line -match '^\s*DLL Name:\s*(\S+)\s*$') {
            [void]$names.Add($Matches[1])
        }
    }
    return $names.ToArray()
}

function Find-SslLinkLibraries {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PerlExe,
        [Parameter(Mandatory = $true)]
        [System.Collections.Generic.List[string]]$SearchDirs
    )

    $incProbe = Invoke-QuietProbe -FilePath $PerlExe -ArgumentList @(
        '-e',
        'print join chr(10), @INC'
    )
    $ssleayDll = $null
    if ($incProbe.ExitCode -eq 0 -and -not [string]::IsNullOrWhiteSpace($incProbe.Output)) {
        foreach ($incDir in ($incProbe.Output -split "`r?`n")) {
            if ([string]::IsNullOrWhiteSpace($incDir)) { continue }
            foreach ($rel in @('auto\Net\SSLeay\SSLeay.xs.dll', 'auto\Net\SSLeay\SSLeay.dll')) {
                $candidate = Join-Path $incDir $rel
                if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                    $ssleayDll = [IO.Path]::GetFullPath($candidate)
                    break
                }
            }
            if ($ssleayDll) { break }
        }
    }

    $objdumpExe = Find-ObjdumpExecutable -SearchDirs $SearchDirs
    $resolved = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    if ($ssleayDll -and $objdumpExe) {
        $queue = [System.Collections.Generic.Queue[string]]::new()
        $visited = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $queue.Enqueue($ssleayDll)
        [void]$visited.Add($ssleayDll)

        while ($queue.Count -gt 0) {
            $current = $queue.Dequeue()
            foreach ($dllName in (Get-PeImportedDllNames -ObjdumpExe $objdumpExe -BinaryPath $current)) {
                if ($dllName -match '^perl\d*\.dll$') { continue }
                $isRoot = ($current -eq $ssleayDll)
                if ($isRoot -and $dllName -notmatch '^(libcrypto|libssl|libeay32|ssleay32)') { continue }

                $dllPath = Find-DllInSearchDirs -DllName $dllName -SearchDirs $SearchDirs
                if (-not $dllPath) { continue }

                if ($seen.Add($dllPath)) {
                    [void]$resolved.Add($dllPath)
                }
                if ($visited.Add($dllPath)) {
                    $queue.Enqueue($dllPath)
                }
            }
        }
    }

    if ($resolved.Count -eq 0) {
        foreach ($dir in $SearchDirs) {
            $crypto = @(Get-ChildItem -LiteralPath $dir -Filter 'libcrypto*.dll' -File -ErrorAction SilentlyContinue)
            if ($crypto.Count -eq 0) {
                $crypto = @(Get-ChildItem -LiteralPath $dir -Filter 'libeay32*.dll' -File -ErrorAction SilentlyContinue)
            }
            $ssl = @(Get-ChildItem -LiteralPath $dir -Filter 'libssl*.dll' -File -ErrorAction SilentlyContinue)
            if ($ssl.Count -eq 0) {
                $ssl = @(Get-ChildItem -LiteralPath $dir -Filter 'ssleay32*.dll' -File -ErrorAction SilentlyContinue)
            }
            if ($crypto.Count -gt 0 -and $ssl.Count -gt 0) {
                foreach ($f in @($crypto + $ssl)) {
                    $full = [IO.Path]::GetFullPath($f.FullName)
                    if ($seen.Add($full)) { [void]$resolved.Add($full) }
                }
                break
            }
        }
    }

    $hasCrypto = $false
    $hasSsl = $false
    foreach ($path in $resolved) {
        $leaf = [IO.Path]::GetFileName($path)
        if ($leaf -match '^(libcrypto|libeay32)') { $hasCrypto = $true }
        if ($leaf -match '^(libssl|ssleay32)') { $hasSsl = $true }
    }
    if (-not $hasCrypto -or -not $hasSsl) {
        throw "OpenSSL DLLs (libcrypto/libssl) not found for Perl ($PerlExe). Searched: $($SearchDirs -join '; ')"
    }

    return ,$resolved
}

$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$directory = Join-Path $temp ('openkore-wx-packer-' + [Guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $directory) { throw 'Temporary directory already exists' }
$null = New-Item -ItemType Directory -Path $directory

$previousPath = $env:PATH
$previousPerl5Lib = $env:PERL5LIB
$previousPerlBadLang = $env:PERL_BADLANG
$env:PERL_BADLANG = '0'

try {
    $perlExe = Find-PerlExecutable
    $perlBin = Split-Path -Parent $perlExe
    $perlDir = Split-Path -Parent $perlBin
    $distRoot = if ($perlDir) { Split-Path -Parent $perlDir } else { $null }

    $extraPaths = [System.Collections.Generic.List[string]]::new()
    foreach ($dir in @(
        $perlBin,
        $(if ($perlDir) { Join-Path $perlDir 'site\bin' }),
        $(if ($distRoot) { Join-Path $distRoot 'c\bin' })
    )) {
        if ($dir -and (Test-Path -LiteralPath $dir -PathType Container)) {
            [void]$extraPaths.Add($dir)
        }
    }
    if ($extraPaths.Count -gt 0) {
        $env:PATH = ($extraPaths -join ';') + ';' + $previousPath
    }

    $archCheck = Invoke-QuietProbe -FilePath $perlExe -ArgumentList @('-MConfig', '-e', 'exit($Config{ptrsize} == 4 ? 0 : 1)')
    if ($archCheck.ExitCode -ne 0) { throw "32-bit Perl is required (found: $perlExe)" }
    $parCheck = Invoke-QuietProbe -FilePath $perlExe -ArgumentList @('-MPAR::Packer', '-e', 'print $PAR::Packer::VERSION')
    if ($parCheck.ExitCode -ne 0 -or $parCheck.Output -ne '1.064') { throw "PAR::Packer 1.064 is required (perl: $perlExe)" }

    $wxCheck = Invoke-QuietProbe -FilePath $perlExe -ArgumentList @('-MWx', '-e', 'exit(Wx::wxVERSION() >= 3.003001 ? 0 : 1)')
    if ($wxCheck.ExitCode -ne 0) { throw "wxWidgets 3.3.1 or newer is required for native dark mode (perl: $perlExe)" }

    $dllSearchDirs = Find-PerlLibrarySearchDirs -PerlExe $perlExe -PerlBin $perlBin -PerlDir $perlDir -DistRoot $distRoot
    $sslDlls = Find-SslLinkLibraries -PerlExe $perlExe -SearchDirs $dllSearchDirs
    $sslArguments = @($sslDlls | ForEach-Object { '-l'; $_ })

    $archive = Join-Path $directory 'PAR-Packer-1.064.tar.gz'
    $localCache = Find-LocalParPackerArchive -PerlExe $perlExe
    if ($env:OPENKORE_PAR_PACKER_ARCHIVE) {
        Copy-Item -LiteralPath $env:OPENKORE_PAR_PACKER_ARCHIVE -Destination $archive
    } elseif ($localCache) {
        Copy-Item -LiteralPath $localCache -Destination $archive
    } else {
        Invoke-WebRequest -Uri 'https://cpan.metacpan.org/authors/id/R/RS/RSCHUPP/PAR-Packer-1.064.tar.gz' -OutFile $archive -UseBasicParsing
    }

    $stream = [IO.File]::OpenRead($archive)
    try { $hash = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($stream))).Replace('-', '') } finally { $stream.Dispose() }
    if ($hash -ne '0FC063E448E34F7CB5C69C6BE5B2258F7150187B33140DEDABD53A2C34CA3CBA') { throw 'Unexpected PAR::Packer archive hash' }

    Invoke-StreamedCommand -FilePath 'tar.exe' -ArgumentList @('-xzf', $archive, '-C', $directory) -FailureMessage 'Cannot extract PAR::Packer source'

    $source = Join-Path $directory 'PAR-Packer-1.064'
    $boot = Join-Path $source 'myldr\boot.c'
    $text = [IO.File]::ReadAllText($boot)
    $old = '    rc = _wspawnvp(P_WAIT, w_my_perl, (const wchar_t* const*)w_argv);'
    $replacement = @'
    {
        if (!par_getenv("wx_msw_dark_mode"))
            par_setenv("wx_msw_dark_mode", "1");
        intptr_t child = _wspawnvp(P_NOWAIT, w_my_perl, (const wchar_t* const*)w_argv);
        rc = -1;
        if (child != -1) {
            DWORD child_pid = GetProcessId((HANDLE) child);
            DWORD initial[64], *clients = initial, capacity = 64;
            BOOL observed = FALSE;
            while (child_pid && WaitForSingleObject((HANDLE) child, 25) == WAIT_TIMEOUT) {
                DWORD count = GetConsoleProcessList(clients, capacity), i;
                BOOL attached = FALSE;
                if (!count) break;
                if (count > capacity) {
                    DWORD *larger = (DWORD *)malloc(count * sizeof(DWORD));
                    if (!larger) break;
                    if (clients != initial) free(clients);
                    clients = larger;
                    capacity = count;
                    continue;
                }
                for (i = 0; i < count; ++i)
                    if (clients[i] == child_pid) attached = TRUE;
                if (attached) observed = TRUE;
                else if (observed) {
                    FreeConsole();
                    break;
                }
            }
            if (clients != initial) free(clients);
            if (WaitForSingleObject((HANDLE) child, INFINITE) == WAIT_OBJECT_0) {
                DWORD code;
                if (GetExitCodeProcess((HANDLE) child, &code)) rc = (int) code;
            }
            CloseHandle((HANDLE) child);
        }
    }
'@
    if ($text.Split(@($old), [StringSplitOptions]::None).Count -ne 2) { throw 'Unexpected PAR::Packer source' }
    [IO.File]::WriteAllText($boot, $text.Replace($old, $replacement), [Text.Encoding]::ASCII)

    if ($resolvedIconPath) {
        $targetIcon = Join-Path $source 'myldr\winres\pp.ico'
        if (-not (Test-Path -LiteralPath $targetIcon -PathType Leaf)) {
            throw "Expected PAR::Packer icon resource not found: $targetIcon"
        }
        Copy-Item -LiteralPath $resolvedIconPath -Destination $targetIcon -Force
    }

    Push-Location $source
    try {
        Invoke-StreamedCommand -FilePath $perlExe -ArgumentList @('Makefile.PL') -FailureMessage 'PAR::Packer configuration failed'
        Invoke-StreamedCommand -FilePath 'gmake' -FailureMessage 'PAR::Packer build failed'
    } finally { Pop-Location }

    $overlay = Join-Path $directory 'overlay'
    $static = Join-Path $overlay 'PAR\StrippedPARL'
    New-Item -ItemType Directory -Path $static -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $source 'myldr\Static.pm') -Destination $static
    $dynamicPm = Join-Path $source 'myldr\Dynamic.pm'
    if (Test-Path -LiteralPath $dynamicPm -PathType Leaf) {
        Copy-Item -LiteralPath $dynamicPm -Destination $static
    }

    $env:PERL5LIB = if ($previousPerl5Lib) { "$overlay;$previousPerl5Lib" } else { $overlay }
    $buildExe = Join-Path $directory 'openkore.exe'
    $arguments = @('-lib', 'src', '-M', 'LWP::Protocol::https', '-M', 'IO::Socket::SSL',
        '-M', 'Net::SSLeay', '-M', 'Mozilla::CA') + $sslArguments + @(
        '-o', $buildExe, 'start.pl', '--module', 'Wx::Perl::Packager', '--module', 'Wx',
        '--module', 'Wx::', '--module', 'Win32::GUI', '--module', 'Win32::GUI::Constants',
        '--module', 'Tk', '--module', 'Tk::', '--module', 'Win32::API')
    Push-Location $repo
    try {
        Invoke-StreamedCommand -FilePath 'wxpar' -ArgumentList $arguments -FailureMessage 'wxpar failed'
        if (-not (Test-Path -LiteralPath $buildExe -PathType Leaf) -or (Get-Item -LiteralPath $buildExe).Length -eq 0) {
            throw 'wxpar did not produce an executable'
        }
        Invoke-StreamedCommand -FilePath $buildExe -ArgumentList @('--version') -FailureMessage 'Executable version check failed'
        Move-Item -LiteralPath $buildExe -Destination (Join-Path $repo 'openkore.exe') -Force
    } finally { Pop-Location }
} finally {
    $env:PATH = $previousPath
    $env:PERL5LIB = $previousPerl5Lib
    if ($null -eq $previousPerlBadLang) { Remove-Item Env:PERL_BADLANG -ErrorAction SilentlyContinue } else { $env:PERL_BADLANG = $previousPerlBadLang }
    $target = [IO.Path]::GetFullPath($directory)
    if (-not $target.StartsWith($temp, [StringComparison]::OrdinalIgnoreCase) -or $target -eq $temp) { throw 'Invalid temporary directory' }
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
}
