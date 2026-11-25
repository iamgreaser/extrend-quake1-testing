#include <stddef.h>
#include <stdint.h>
#include <unistd.h>

#include "extrend.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <sys/inotify.h>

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
// Renderer transfer
//

void xtr_update_renderer_transfer(xtr_handle_t *xtr) {
	size_t len;
	ssize_t bs;
	int err;
	const struct inotify_event *ino;

	// CHECK: Do we need to switch over to a new renderer?
	// It seems that a read() can only return full events, and spews EINVAL if the buffer is too small...
	while (true) {
		ino = (const struct inotify_event *)(xtr->inotify_msg_buf);

		while (true) {
			// Drain current messages
			len = sizeof(struct inotify_event);
			if (xtr->inotify_msg_len >= len) {
				len += ino->len;
				xtrint_assert(len <= sizeof(xtr->inotify_msg_buf), "message from inotify is too large!");
			}
			if (xtr->inotify_msg_len < len) {
				break;
			}
			fprintf(stderr, "TODO inotify %d %08X %08X \"%s\"\n", ino->wd, ino->mask, ino->cookie, ino->name);
			if (xtr->inotify_msg_len > len) {
				memmove(&xtr->inotify_msg_buf[0], &xtr->inotify_msg_buf[len], xtr->inotify_msg_len - len);
			}
			xtr->inotify_msg_len -= len;
		}

		bs = read(xtr->inotify_fd, &xtr->inotify_msg_buf[xtr->inotify_msg_len], sizeof(xtr->inotify_msg_buf) - xtr->inotify_msg_len);
		if (bs < 0) {
			err = errno;
			if (err == EWOULDBLOCK) {
				break;
			} else {
				perror("read(inotify_fd)");
				xtrint_assert(false, "got error when reading inotify for updates to the renderer");
			}
		} else {
			xtr->inotify_msg_len += (size_t)bs;
		}
	}
}

//
// Public API
//

xtr_result_t xtr_connection_open(xtr_handle_t *xtr) {
	xtr_time_usec_t now;
	int stdout_pipe[2], stdin_pipe[2];
	char *const exe_argv[] = {
		"./extrend/zig-out/bin/extrend",
		NULL,
	};
	pid_t pid_fork;

	// Initialise the structure
	memset(xtr, 0, sizeof(*xtr));
	xtr->fd_out_real = -1;
	xtr->fd_in_real = -1;
	xtr->inotify_fd = -1;
	xtr->inotify_watch_extrend = -1;

	// Set up inotify hook to detect updates
	xtr->inotify_fd = inotify_init1(O_NONBLOCK);
	if (xtr->inotify_fd < 0) {
		perror("inotify_init1(xtr_connection_open)");
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}
	xtr->inotify_watch_extrend = inotify_add_watch(xtr->inotify_fd, "extrend/zig-out/bin/", IN_MOVED_TO);
	if (xtr->inotify_watch_extrend < 0) {
		perror("inotify_add_watch(xtr_connection_open, extrend/zig-out/bin/)");
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}

	// Run the actual renderer
	if (pipe(stdout_pipe) < 0) {
		perror("pipe(xtr_connection_open, stdout_pipe)");
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}
	if (pipe(stdin_pipe) < 0) {
		perror("pipe(xtr_connection_open, stdin_pipe)");
		close(stdout_pipe[0]);
		close(stdout_pipe[1]);
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	}
	pid_fork = fork();
	if (pid_fork < 0) {
		perror("fork(xtr_connection_open)");
		close(stdout_pipe[0]);
		close(stdout_pipe[1]);
		close(stdin_pipe[0]);
		close(stdin_pipe[1]);
		xtr_connection_close(xtr);
		return XTR_ERROR_MISC_FAILURE;
	} else if (pid_fork == 0) {
		// Child process
		if (dup2(stdin_pipe[0], STDIN_FILENO) < 0) {
			perror("dup2(xtr_connection_open:child, stdin)");
			abort();
		}
		if (dup2(stdout_pipe[1], STDOUT_FILENO) < 0) {
			perror("dup2(xtr_connection_open:child, stdout)");
			abort();
		}
		close(stdout_pipe[0]);
		close(stdout_pipe[1]);
		close(stdin_pipe[0]);
		close(stdin_pipe[1]);
		execv(exe_argv[0], exe_argv);
		perror("execv(xtr_connection_open)");
		abort();
	}

	xtr->pid_child = pid_fork;
	xtr->fd_in_real = stdout_pipe[0];
	xtr->fd_out_real = stdin_pipe[1];
	close(stdout_pipe[1]);
	close(stdin_pipe[0]);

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
	if (xtr->inotify_fd >= 0) {
		close(xtr->inotify_fd);
		xtr->inotify_fd = -1;
	}
	// We don't actually care about freeing these handles up...
	xtr->inotify_watch_extrend = -1;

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

	xtr_update_renderer_transfer(xtr);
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
