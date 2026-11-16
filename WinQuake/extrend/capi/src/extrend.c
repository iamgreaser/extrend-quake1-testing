#include "extrend.h"

#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

xtr_result_t xtr_open(xtr_handle_t *xtr) {
	// Initialise the structure
	memset(xtr, 0, sizeof(*xtr));
	xtr->fd = -1;

	// Dump into a file
	xtr->fd = open("protodump.binlog", O_WRONLY|O_CREAT, 0600);
	if (xtr->fd < 0) {
		perror("open(xtr_open)");
		xtr->fd = -1;
		xtr_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}

	return XTR_OK;
}

void xtr_close(xtr_handle_t *xtr) {
	if (xtr->fd >= 0) {
		(void)close(xtr->fd);
		xtr->fd = -1;
	}
}
