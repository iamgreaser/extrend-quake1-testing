#include <stddef.h>
#include <stdint.h>

#include "extrend.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static void xtrint_assert(int must_be_true, const char *msg_on_false) {
	if (!must_be_true) {
		fprintf(stderr, "xtr: FATAL ERROR: %s\n", msg_on_false);
		exit(1);
	}
}

//
// Packet writing
//

static void xtrint_packet_write_block(xtr_handle_t *xtr, const uint8_t *buf, size_t sz) {
	xtrint_assert(sz <= XTR_PACKET_MAX_SIZE - xtr->packet_buf_used, "INTERNAL ERROR: tried to write too large of a packet without chunking it!");
	memcpy(&xtr->packet_buf[xtr->packet_buf_used], buf, sz);
	xtr->packet_buf_used += sz;
}

static size_t xtrint_packet_remaining_write_size(xtr_handle_t *xtr) {
	return XTR_PACKET_MAX_SIZE - xtr->packet_buf_used;
}

// FIXME: Assumes a little-endian CPU!
static void xtrint_packet_write_u8(xtr_handle_t *xtr, uint8_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_u16le(xtr_handle_t *xtr, uint16_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_u32le(xtr_handle_t *xtr, uint32_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_u64le(xtr_handle_t *xtr, uint64_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_i8(xtr_handle_t *xtr, int8_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_i16le(xtr_handle_t *xtr, int16_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_i32le(xtr_handle_t *xtr, int32_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }
static void xtrint_packet_write_i64le(xtr_handle_t *xtr, int64_t v) { xtrint_packet_write_block(xtr, (const uint8_t *)&v, sizeof(v)); }

static void xtrint_packet_start(xtr_handle_t *xtr, xtr_msgtype_t msgtype) {
	xtrint_assert(xtr->packet_buf_used == 0, "xtrint_packet_start while already building a packet!");
	xtrint_packet_write_u32le(xtr, 0); // Skip length
	xtrint_packet_write_u16le(xtr, (uint16_t)msgtype);
}

static void xtrint_packet_end(xtr_handle_t *xtr) {
	size_t offs = 0;
	ssize_t write_result;
	size_t saved_offs;

	xtrint_assert(xtr->packet_buf_used != 0, "xtrint_packet_end but there is no packet being built!");

	// Backfill length
	saved_offs = xtr->packet_buf_used;
	xtr->packet_buf_used = 0;
	xtrint_packet_write_u32le(xtr, (uint32_t)(saved_offs - 4));
	xtr->packet_buf_used = saved_offs;

	if (xtr->fd_out_real >= 0) {
		offs = 0;
		while (offs < xtr->packet_buf_used) {
			write_result = write(xtr->fd_out_real, &xtr->packet_buf[offs], xtr->packet_buf_used - offs);
			if (write_result < 0) {
				perror("write(xtrint_write_all)");
				xtrint_assert(false, "failed to write data block to output (real)");
				return;
			} else if (write_result == 0) {
				xtrint_assert(false, "end-of-stream when attempting to write data block to output (real)");
			} else {
				offs += (size_t)write_result;
			}
		}
	}

	if (xtr->fd_out_file >= 0) {
		offs = 0;
		while (offs < xtr->packet_buf_used) {
			write_result = write(xtr->fd_out_file, &xtr->packet_buf[offs], xtr->packet_buf_used - offs);
			if (write_result < 0) {
				perror("write(xtrint_write_all)");
				xtrint_assert(false, "failed to write data block to output (file)");
				return;
			} else if (write_result == 0) {
				xtrint_assert(false, "end-of-stream when attempting to write data block to output (file)");
			} else {
				offs += (size_t)write_result;
			}
		}
	}

	xtr->packet_buf_used = 0;
}

//
// Time fetching
//
static void xtrint_time_fetch_usec(xtr_handle_t *xtr, xtr_time_usec_t *time_out) {
	struct timespec tp;
	int fetch_result;
	xtr_time_usec_t usec;

	memset(&tp, 0, sizeof(tp));
	fetch_result = clock_gettime(CLOCK_MONOTONIC, &tp);
	xtrint_assert(fetch_result == 0, "could not fetch monotonic clock time");
	usec = (xtr_time_usec_t)(tp.tv_nsec / 1000);
	usec += ((xtr_time_usec_t)tp.tv_sec) * (xtr_time_usec_t)(1000*1000);
	usec -= xtr->init_time_usec;
	*time_out = usec;
}

//
// Public API
//

xtr_result_t xtr_connection_open(xtr_handle_t *xtr) {
	xtr_time_usec_t now;

	// Initialise the structure
	memset(xtr, 0, sizeof(*xtr));
	xtr->fd_out_file = -1;
	xtr->fd_out_real = -1;
	xtr->fd_in_real = -1;

#if 0
	// Dump into a file
	xtr->fd_out_file = open("protodump.binlog", O_WRONLY|O_CREAT|O_TRUNC, 0600);
	if (xtr->fd_out_file < 0) {
		perror("open(xtr_connection_open)");
		xtr->fd_out_file = -1;
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}
#endif

	// Run the actual renderer
	xtr->fp_real = popen("./extrend/zig-out/bin/extrend", "w");
	if (xtr->fp_real == NULL) {
		perror("popen(xtr_connection_open)");
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}
	xtr->fd_out_real = fileno(xtr->fp_real);

	// Set initial time
	xtr->init_time_usec = 0;
	xtrint_time_fetch_usec(xtr, &(xtr->init_time_usec));

	// Emit initial time
	xtrint_time_fetch_usec(xtr, &now);
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_CURRENT_TIME);
		xtrint_packet_write_i64le(xtr, now);
		xtrint_packet_end(xtr);
	}

	// Return!
	return XTR_OK;
}

void xtr_connection_close(xtr_handle_t *xtr) {
	if (xtr->fd_out_file >= 0) {
		(void)close(xtr->fd_out_file);
		xtr->fd_out_file = -1;
	}
	if (xtr->fp_real != NULL) {
		(void)fclose(xtr->fp_real);
		xtr->fp_real = NULL;
		xtr->fd_out_real = -1;
		xtr->fd_in_real = -1;
	}
	if (xtr->fd_out_real >= 0) {
		(void)close(xtr->fd_out_real);
		xtr->fd_out_real = -1;
	}
	if (xtr->fd_in_real >= 0) {
		(void)close(xtr->fd_in_real);
		xtr->fd_in_real = -1;
	}
}

void xtr_frame_start(xtr_handle_t *xtr) {
	xtrint_assert(!xtr->frame_started_bool, "xtr_frame_start called during active frame!");
	xtr->frame_started_bool = XTR_TRUE;
	xtrint_time_fetch_usec(xtr, &(xtr->frame_started_at_usec));
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_FRAME_START);
		xtrint_packet_write_i64le(xtr, xtr->frame_started_at_usec);
		xtrint_packet_end(xtr);
	}
}

void xtr_frame_end(xtr_handle_t *xtr) {
	xtr_time_usec_t now;

	xtrint_assert(xtr->frame_started_bool, "xtr_frame_end called but there is no active frame!");
	xtr->frame_started_bool = XTR_FALSE;
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_FRAME_END);
		xtrint_time_fetch_usec(xtr, &now);
		xtrint_packet_write_i64le(xtr, now);
		xtrint_packet_end(xtr);
	}
}

void xtr_engine_time(xtr_handle_t *xtr, double engine_now, double delta1_sec) {
	xtr_time_usec_t now;

	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_ENGINE_TIME);
		xtrint_time_fetch_usec(xtr, &now);
		xtrint_packet_write_i64le(xtr, now);
		xtrint_packet_write_i64le(xtr, *(uint64_t *)&engine_now);
		xtrint_packet_write_i64le(xtr, *(uint64_t *)&delta1_sec);
		xtrint_packet_end(xtr);
	}
}

void xtr_camera_set(xtr_handle_t *xtr, int camera_idx, float *mat4_view, float *mat4_proj) {
	int i;

	xtrint_assert(camera_idx >= 1 && camera_idx <= 0xFFFF, "invalid camera index for xtr_camera_set");
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_CAMERA_CONTROL_CAMERA_SET);
		xtrint_packet_write_u16le(xtr, camera_idx);
		for (i = 0; i < 4*4; i++) {
			xtrint_packet_write_u32le(xtr, *(uint32_t *)&mat4_view[i]);
		}
		for (i = 0; i < 4*4; i++) {
			xtrint_packet_write_u32le(xtr, *(uint32_t *)&mat4_proj[i]);
		}
		xtrint_packet_end(xtr);
	}
}

void xtr_buffer_deallocate(xtr_handle_t *xtr, unsigned int buffer_idx) {
	xtrint_assert(buffer_idx >= 1 && buffer_idx <= 0xFFFF, "invalid buffer index for xtr_buffer_deallocate");
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_DEALLOCATE);
		xtrint_packet_write_u16le(xtr, buffer_idx);
		xtrint_packet_end(xtr);
	}
}

void xtr_buffer_allocate(xtr_handle_t *xtr, unsigned int buffer_idx, unsigned int size, xtr_buffer_type_t buffer_type, xtr_access_hint_t access_hint) {
	xtrint_assert(buffer_idx >= 1 && buffer_idx <= 0xFFFF, "invalid buffer index for xtr_buffer_allocate");
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_ALLOCATE);
		xtrint_packet_write_u16le(xtr, buffer_idx);
		xtrint_packet_write_u32le(xtr, size);
		xtrint_packet_write_u8(xtr, buffer_type);
		xtrint_packet_write_u8(xtr, access_hint);
		xtrint_packet_end(xtr);
	}
}

void xtr_buffer_load(xtr_handle_t *xtr, unsigned int buffer_idx, unsigned int offset, size_t size, const void *data) {
	size_t src_offs = 0;
	size_t remainder = 0;
	uint32_t dst_offs = offset;

	xtrint_assert(buffer_idx >= 1 && buffer_idx <= 0xFFFF, "invalid buffer index for xtr_buffer_load");
	
	while (src_offs < size) {
		xtrint_packet_start(xtr, XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_LOAD);
		xtrint_packet_write_u16le(xtr, buffer_idx);
		xtrint_packet_write_u32le(xtr, dst_offs);
		remainder = xtrint_packet_remaining_write_size(xtr);
		if (remainder > size - src_offs) {
			remainder = size - src_offs;
		}
		xtrint_packet_write_block(xtr, &(((const uint8_t *)data)[src_offs]), remainder);
		src_offs += remainder;
		dst_offs += (uint32_t)remainder;
		xtrint_packet_end(xtr);
	}
}

void xtr_texture_deallocate(xtr_handle_t *xtr, unsigned int texture_idx) {
	xtrint_assert(texture_idx >= 1 && texture_idx <= 0xFFFF, "invalid texture index for xtr_texture_deallocate");
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_DEALLOCATE);
		xtrint_packet_write_u16le(xtr, texture_idx);
		xtrint_packet_end(xtr);
	}
}

void xtr_texture_allocate_2d(xtr_handle_t *xtr, unsigned int texture_idx, xtr_texture_data_type_t data_type, xtr_texture_interpolation_t interpolation, unsigned int x_len, unsigned int y_len) {
	xtrint_assert(texture_idx >= 1 && texture_idx <= 0xFFFF, "invalid texture index for xtr_texture_allocate_2d");
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_ALLOCATE_2D);
		xtrint_packet_write_u16le(xtr, texture_idx);
		xtrint_packet_write_u16le(xtr, data_type);
		xtrint_packet_write_u8(xtr, interpolation);
		xtrint_packet_write_u16le(xtr, x_len);
		xtrint_packet_write_u16le(xtr, y_len);
		xtrint_packet_end(xtr);
	}
}

void xtr_texture_load_2d(xtr_handle_t *xtr, unsigned int texture_idx, unsigned int x_offset, unsigned int y_offset, unsigned int x_len, unsigned int y_len, size_t bytes_per_pixel, size_t size, const void *data) {
	unsigned int y;
	unsigned int lines;
	size_t src_offs = 0;

	xtrint_assert(texture_idx >= 1 && texture_idx <= 0xFFFF, "invalid texture index for xtr_texture_load_2d");
	xtrint_assert(x_len * y_len * bytes_per_pixel == size, "buffer size mismatch");

	// TODO: More than one line at a time
	lines = 1;
	
	for (y = 0; y < y_len; y += lines) {
		if (lines > y_len - y) {
			lines = y_len - y;
		}
		xtrint_packet_start(xtr, XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_LOAD_2D);
		xtrint_packet_write_u16le(xtr, texture_idx);
		xtrint_packet_write_u16le(xtr, x_offset);
		xtrint_packet_write_u16le(xtr, y_offset + y);
		xtrint_packet_write_u16le(xtr, x_len);
		xtrint_packet_write_u16le(xtr, lines);
		xtrint_packet_write_block(xtr, &(((const uint8_t *)data)[src_offs]), bytes_per_pixel * x_len * lines);
		src_offs += bytes_per_pixel * x_len * lines;
		xtrint_packet_end(xtr);
	}
}
