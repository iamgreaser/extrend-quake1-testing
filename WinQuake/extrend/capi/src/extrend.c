// required for splice()
#define _GNU_SOURCE

#include <stddef.h>
#include <stdint.h>
#include <unistd.h>

#include "extrend.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <sys/inotify.h>

static xtr_result_t xtrint_spawn_child(xtr_handle_t *xtr, pid_t *ppid, int *pstdin, int *pstdout);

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
	xtrint_assert(sz <= XTR_PACKET_MAX_SIZE - xtr->send_buf_used, "INTERNAL ERROR: tried to write too large of a packet without chunking it!");
	memcpy(&xtr->send_buf[xtr->send_buf_used], buf, sz);
	xtr->send_buf_used += sz;
}

static size_t xtrint_packet_remaining_write_size(xtr_handle_t *xtr) {
	return XTR_PACKET_MAX_SIZE - xtr->send_buf_used;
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
	xtrint_assert(xtr->send_buf_used == 0, "xtrint_packet_start while already building a packet!");
	xtrint_packet_write_u32le(xtr, 0); // Skip length
	xtrint_packet_write_u16le(xtr, (uint16_t)msgtype);
}

static void xtrint_packet_end_fd(xtr_handle_t *xtr, int out_fd) {
	size_t offs = 0;
	ssize_t write_result;
	size_t saved_offs;

	xtrint_assert(xtr->send_buf_used != 0, "xtrint_packet_end but there is no packet being built!");

	// Backfill length
	saved_offs = xtr->send_buf_used;
	xtr->send_buf_used = 0;
	xtrint_packet_write_u32le(xtr, (uint32_t)(saved_offs - 4));
	xtr->send_buf_used = saved_offs;

	if (xtr->fd_stdin_child >= 0) {
		offs = 0;
		while (offs < xtr->send_buf_used) {
			write_result = write(out_fd, &xtr->send_buf[offs], xtr->send_buf_used - offs);
			if (write_result < 0) {
				perror("write(xtrint_write_all)");
				xtrint_assert(XTR_FALSE, "failed to write data block to output (real)");
				return;
			} else if (write_result == 0) {
				xtrint_assert(XTR_FALSE, "end-of-stream when attempting to write data block to output (real)");
			} else {
				offs += (size_t)write_result;
			}
		}
	}

	xtr->send_buf_used = 0;
}

static void xtrint_packet_end(xtr_handle_t *xtr) {
	xtrint_packet_end_fd(xtr, xtr->fd_stdin_child);
}

//
// Packet reading
//

static xtr_bool_t xtrint_poll_read_packet(xtr_handle_t *xtr, int fd, uint8_t *buf, size_t *pused) {
	struct pollfd fds[1];
	ssize_t bs;
	ssize_t needed_bs;

	while (XTR_TRUE) {
		memset(fds, 0, sizeof(fds));
		fds[0].fd = fd;
		fds[0].events = POLLIN;
		if (poll(fds, sizeof(fds)/sizeof(fds[0]), 0) < 0) {
			perror("poll");
			xtrint_assert(XTR_FALSE, "error when trying to poll packet");
		}

		//printf("poll %08X\n", (unsigned int)(fds[0].revents));
		if ((fds[0].revents & POLLIN) == 0) {
			return XTR_FALSE;
		}

		// Compute length
		needed_bs = 4;
		if (*pused >= needed_bs) {
			// FIXME: Assumes a little-endian CPU!
			// FIXME: Assumes the CPU has no problems with unaligned memory access!
			needed_bs += *(uint32_t *)(&buf[0]);
			xtrint_assert(needed_bs <= 4 + XTR_PACKET_MAX_SIZE, "received packet too long");
		}

		//printf("need bytes %u preloaded %u\n", (unsigned int)(needed_bs), (unsigned int)*pused);

		// Ensure we have that much
		if (*pused < needed_bs) {
			bs = read(fd, &buf[*pused], needed_bs - *pused);
			printf("need bytes %u got %d\n", (unsigned int)(needed_bs - *pused), (int)bs);
			if (bs < 0) {
				perror("read");
				xtrint_assert(XTR_FALSE, "error when trying to read packet");
			} else if (bs == 0) {
				xtrint_assert(XTR_FALSE, "unexpected EOF");
				return XTR_FALSE;
			} else {
				xtrint_assert(bs <= needed_bs - *pused, "OS API BUG: over-read!");
				*pused += bs;
				if (!(*pused >= needed_bs && needed_bs > 4)) {
					continue;
				}
			}
		}

		// We have enough, so process this packet!
		return XTR_TRUE;
	}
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

xtr_result_t xtrint_try_init_renderer_transfer(xtr_handle_t *xtr) {
	xtr_result_t result;
	xtr_time_usec_t t_start;
	xtr_time_usec_t t_end;

	// Start timing how long this takes
	xtrint_time_fetch_usec(xtr, &t_start);

	// Spawn a new renderer process
	result = xtrint_spawn_child(xtr, &(xtr->pid_new), &(xtr->fd_stdin_new), &(xtr->fd_stdout_new));
	if (result != XTR_OK) {
		return result;
	}

	xtr->waiting_for_new_renderer = XTR_TRUE;

	// Report
	xtrint_time_fetch_usec(xtr, &t_end);
	printf("time taken to spawn process: %3u.%06u sec\n", (unsigned int)((t_end-t_start)/(1000*1000)), (unsigned int)((t_end-t_start)%(1000*1000)));
	return XTR_OK;
}

void xtrint_perform_renderer_transfer(xtr_handle_t *xtr) {
	ssize_t read_bs;
	size_t total_dump_size;
	xtr_time_usec_t now;
	xtr_time_usec_t t_start;
	xtr_time_usec_t t_end;

	// Start timing how long this takes
	xtrint_time_fetch_usec(xtr, &t_start);

	// Trigger a state dump and a shutdown
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_STATE_CONTROL_STATE_DUMP_REQUEST);
		xtrint_packet_write_i64le(xtr, now);
		xtrint_packet_end(xtr);
	}
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_STATE_CONTROL_SHUTDOWN_REQUEST);
		xtrint_packet_write_i64le(xtr, now);
		xtrint_packet_end(xtr);
	}

	// Drain it!
	fprintf(stderr, "attempting state copy\n");
	total_dump_size = 0;
	while (XTR_TRUE) {
		read_bs = splice(xtr->fd_stdout_child, NULL, xtr->fd_stdin_new, NULL, 1024*1024, 0);
		//fprintf(stderr, "read: %d\n", (int)read_bs);
		if (read_bs == 0) {
			break;
		} else if (read_bs < 0) {
			perror("tee(renderer state dump)");
			xtrint_assert(XTR_FALSE, "copying state to new renderer failed!");
		}
		total_dump_size += (size_t)read_bs;
	}
	fprintf(stderr, "total bytes dumped: %lu\n", (unsigned long)total_dump_size);
	fflush(stderr);

	// Close the old outputs
	(void)close(xtr->fd_stdin_child);
	(void)close(xtr->fd_stdout_child);
	// Swap over to new renderer
	xtr->pid_child = xtr->pid_new;
	xtr->fd_stdin_child = xtr->fd_stdin_new;
	xtr->fd_stdout_child = xtr->fd_stdout_new;
	xtr->pid_new = 0;
	xtr->fd_stdin_new = -1;
	xtr->fd_stdout_new = -1;

	// Make sure this is correct!
	// (this check exists to reduce confusion with two renderer versions dumping stuff to stderr if something bad happens)
	xtrint_assert(total_dump_size > 0, "old renderer dumped nothing!");

	// Resync time
	// DISABLED - this is causing frame hitching right now!
	#if 0
	xtrint_time_fetch_usec(xtr, &now);
	{
		xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_CURRENT_TIME);
		xtrint_packet_write_i64le(xtr, now);
		xtrint_packet_end(xtr);
	}
	#endif

	// And we are done!
	xtr->waiting_for_new_renderer = XTR_FALSE;

	// Compute how long that took
	xtrint_time_fetch_usec(xtr, &t_end);
	printf("time taken to transfer state: %3u.%06u sec\n", (unsigned int)((t_end-t_start)/(1000*1000)), (unsigned int)((t_end-t_start)%(1000*1000)));
}

static xtr_bool_t xtrint_update_renderer_transfer(xtr_handle_t *xtr) {
	size_t len;
	ssize_t bs;
	int err;
	const struct inotify_event *ino;

	// CHECK: Do we need to switch over to a new renderer?
	// It seems that a read() can only return full events, and spews EINVAL if the buffer is too small...
	// Poll inotify.
	while (XTR_TRUE) {
		ino = (const struct inotify_event *)(xtr->inotify_msg_buf);

		while (XTR_TRUE) {
			// Drain current messages
			len = sizeof(struct inotify_event);
			if (xtr->inotify_msg_len >= len) {
				len += ino->len;
				xtrint_assert(len <= sizeof(xtr->inotify_msg_buf), "message from inotify is too large!");
			}
			if (xtr->inotify_msg_len < len) {
				break;
			}

			// Handle message
			if (ino->wd == xtr->inotify_watch_extrend && (ino->mask & IN_MOVED_TO) != 0 && !strcmp(ino->name, "extrend")) {
				printf("extrend has been updated, time to transfer!\n");
				if (xtr->waiting_for_new_renderer) {
					printf("old extrend is probably a dud, drop it\n");
					(void)close(xtr->fd_stdin_new);
					(void)close(xtr->fd_stdout_new);
					(void)kill(xtr->pid_new, SIGTERM);
				}
				(void)xtrint_try_init_renderer_transfer(xtr);
			}

			// Next message!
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
				xtrint_assert(XTR_FALSE, "got error when reading inotify for updates to the renderer");
			}
		} else {
			xtr->inotify_msg_len += (size_t)bs;
		}
	}

	if (xtr->waiting_for_new_renderer) {
		// CHECK: What do we have in the read buffer from the new renderer?
		while (xtrint_poll_read_packet(xtr, xtr->fd_stdout_new, xtr->recv_buf_new, &xtr->recv_buf_new_used)) {
			len = xtr->recv_buf_new_used;
			xtr->recv_buf_new_used = 0;
			printf("got a message, %d bytes\n", (int)len);
			if (len < 2) { continue; }

			// FIXME: Assumes a little-endian CPU!
			// FIXME: Assumes the CPU has no problems with unaligned memory access!
			if (*(uint16_t *)&xtr->recv_buf_new[4] == XTR_MSGTYPE_STATE_STATUS_READY) {
				printf("got a ready message, now transferring!\n");
				// Spawn it!
				return XTR_TRUE;
			}
		}
	}

	return XTR_FALSE;
}

static xtr_result_t xtrint_spawn_child(xtr_handle_t *xtr, pid_t *ppid, int *pstdin, int *pstdout) {
	// [0] = read end, [1] = write end
	int stdout_pipe[2], stdin_pipe[2];
	char *const exe_argv[] = {
		"./extrend/zig-out/bin/extrend",
		NULL,
	};
	pid_t pid_fork;

	if (pipe(stdout_pipe) < 0) {
		perror("pipe(xtr_connection_open, stdout_pipe)");
		return XTR_ERROR_MISC_FAILURE;
	}
	if (pipe(stdin_pipe) < 0) {
		perror("pipe(xtr_connection_open, stdin_pipe)");
		close(stdout_pipe[0]);
		close(stdout_pipe[1]);
		return XTR_ERROR_MISC_FAILURE;
	}

	pid_fork = fork();
	if (pid_fork < 0) {
		perror("fork(xtr_connection_open)");
		close(stdout_pipe[0]);
		close(stdout_pipe[1]);
		close(stdin_pipe[0]);
		close(stdin_pipe[1]);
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

	*ppid = pid_fork;
	*pstdout = stdout_pipe[0];
	*pstdin = stdin_pipe[1];
	close(stdout_pipe[1]);
	close(stdin_pipe[0]);
}

//
// Public API
//

xtr_result_t xtr_connection_open(xtr_handle_t *xtr) {
	xtr_result_t result;
	xtr_time_usec_t now;

	// Initialise the structure
	memset(xtr, 0, sizeof(*xtr));
	xtr->fd_stdin_child = -1;
	xtr->fd_stdout_child = -1;
	xtr->fd_stdin_new = -1;
	xtr->fd_stdout_new = -1;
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
	result = xtrint_spawn_child(xtr, &(xtr->pid_child), &(xtr->fd_stdin_child), &(xtr->fd_stdout_child));
	if (result != XTR_OK) {
		return result;
	}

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

	if (xtr->fd_stdin_child >= 0) {
		(void)close(xtr->fd_stdin_child);
		xtr->fd_stdin_child = -1;
	}
	if (xtr->fd_stdout_child >= 0) {
		(void)close(xtr->fd_stdout_child);
		xtr->fd_stdout_child = -1;
	}

	if (xtr->fd_stdin_new >= 0) {
		(void)close(xtr->fd_stdin_new);
		xtr->fd_stdin_new = -1;
	}
	if (xtr->fd_stdout_new >= 0) {
		(void)close(xtr->fd_stdout_new);
		xtr->fd_stdout_new = -1;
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

	if (xtrint_update_renderer_transfer(xtr)) {
		// Send the nonblocking version just before transferring
		{
			xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_FRAME_END_AND_CONTINUE);
			xtrint_time_fetch_usec(xtr, &now);
			xtrint_packet_write_i64le(xtr, now);
			xtrint_packet_end(xtr);
		}

		xtrint_perform_renderer_transfer(xtr);

	} else {
		// Send the normal blocking version
		{
			xtrint_packet_start(xtr, XTR_MSGTYPE_FRAME_CONTROL_FRAME_END);
			xtrint_time_fetch_usec(xtr, &now);
			xtrint_packet_write_i64le(xtr, now);
			xtrint_packet_end(xtr);
		}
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
	size_t line_remainder = 0;
	size_t line_offs = 0;

	xtrint_assert(texture_idx >= 1 && texture_idx <= 0xFFFF, "invalid texture index for xtr_texture_load_2d");
	xtrint_assert(x_len * y_len * bytes_per_pixel == size, "buffer size mismatch");

	for (y = 0; y < y_len; y += lines) {
		// TODO: More than one line at a time if the packet buffer is large enough
		lines = 1;
		if (lines > y_len - y) {
			lines = y_len - y;
		}

		line_offs = 0;
		while (line_offs < x_len) {
			xtrint_packet_start(xtr, XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_LOAD_2D);
			xtrint_packet_write_u16le(xtr, texture_idx);
			xtrint_packet_write_u16le(xtr, x_offset + line_offs);
			xtrint_packet_write_u16le(xtr, y_offset + y);
			line_remainder = (xtrint_packet_remaining_write_size(xtr) - 4) / bytes_per_pixel;
			if (line_remainder > x_len - line_offs) {
				line_remainder = x_len - line_offs;
			} else {
				xtrint_assert(lines == 1, "BUG: attempted a multi-line multi-column transfer");
			}
			xtrint_assert(lines >= 1, "BUG: attempted a 0-line transfer");
			xtrint_packet_write_u16le(xtr, line_remainder);
			xtrint_packet_write_u16le(xtr, lines);
			xtrint_packet_write_block(xtr, &(((const uint8_t *)data)[src_offs]), bytes_per_pixel * line_remainder * lines);
			xtrint_packet_end(xtr);
			line_offs += line_remainder;
			src_offs += bytes_per_pixel * line_remainder * lines;
		}
	}
}
