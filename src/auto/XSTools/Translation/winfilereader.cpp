#include "winfilereader.h"
#include <windows.h>


WinFileReader::WinFileReader (const char *filename)
{
	hFile = INVALID_HANDLE_VALUE;
	hMapFile = NULL;
	size = 0;
	addr = NULL;

	if (filename == NULL || filename[0] == '\0')
		return;

	hFile = CreateFile (filename, GENERIC_READ, FILE_SHARE_READ,
		NULL, OPEN_EXISTING, 0, NULL);
	if (hFile == INVALID_HANDLE_VALUE)
		return;

	size = GetFileSize (hFile, NULL);
	if (size == INVALID_FILE_SIZE || size == 0) {
		CloseHandle (hFile);
		hFile = INVALID_HANDLE_VALUE;
		size = 0;
		return;
	}

	hMapFile = CreateFileMapping (hFile, NULL, PAGE_READONLY,
				      0, size, NULL);
	if (hMapFile == NULL) {
		CloseHandle (hFile);
		hFile = INVALID_HANDLE_VALUE;
		size = 0;
		return;
	}

	addr = (char *) MapViewOfFile (hMapFile, FILE_MAP_READ, 0, 0, size);
	if (addr == NULL) {
		CloseHandle (hMapFile);
		CloseHandle (hFile);
		hMapFile = NULL;
		hFile = INVALID_HANDLE_VALUE;
		size = 0;
		return;
	}
}

WinFileReader::~WinFileReader ()
{
	if (addr != NULL)
		UnmapViewOfFile (addr);
	if (hMapFile != NULL)
		CloseHandle (hMapFile);
	if (hFile != INVALID_HANDLE_VALUE)
		CloseHandle (hFile);
}

bool
WinFileReader::isValid () const
{
	return addr != NULL;
}

unsigned int
WinFileReader::getSize ()
{
	return (unsigned int) size;
}

unsigned int
WinFileReader::readInt (unsigned int offset)
{
	unsigned int *i;
	i = (unsigned int *) &(addr[offset]);
	return *i;
}

const char *
WinFileReader::readStr (unsigned int offset)
{
	const char *s;
	s = (const char *) &(addr[offset]);
	return s;
}
