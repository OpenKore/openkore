#include <sys/types.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>

#include "unixfilereader.h"


UnixFileReader::UnixFileReader (const char *filename)
{
	struct stat buf;
	int fd;

	len = 0;
	addr = NULL;

	if (filename == NULL || filename[0] == '\0')
		return;

	if (stat (filename, &buf) == -1 || buf.st_size <= 0)
		return;

	len = buf.st_size;
	fd = open (filename, O_RDONLY);
	if (fd == -1) {
		len = 0;
		return;
	}

	addr = (char *) mmap (NULL, len, PROT_READ, MAP_PRIVATE, fd, 0);
	close (fd);
	if (addr == MAP_FAILED) {
		addr = NULL;
		len = 0;
	}
}

UnixFileReader::~UnixFileReader ()
{
	if (addr != NULL)
		munmap (addr, len);
}

bool
UnixFileReader::isValid () const
{
	return addr != NULL;
}

unsigned int
UnixFileReader::getSize ()
{
	return (unsigned int) len;
}

unsigned int
UnixFileReader::readInt (unsigned int offset)
{
	unsigned int *i;
	i = (unsigned int *) &(addr[offset]);
	return *i;
}

const char *
UnixFileReader::readStr (unsigned int offset)
{
	const char *s;
	s = (const char *) &(addr[offset]);
	return s;
}
