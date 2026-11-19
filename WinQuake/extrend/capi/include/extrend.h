typedef uint8_t xtr_bool_t;
#define XTR_TRUE ((xtr_bool_t)1)
#define XTR_FALSE ((xtr_bool_t)0)

typedef int64_t xtr_time_usec_t;

// This is an opaque structure.
#define XTR_PACKET_MAX_SIZE 65536
typedef struct xtr_handle_s xtr_handle_t;
struct xtr_handle_s {
	int fd;

	// Time management
	xtr_time_usec_t init_time_usec;

	// Active frame management
	xtr_bool_t frame_started_bool;
	xtr_time_usec_t frame_started_at_usec;

	// Packet buffer
	uint8_t packet_buf[XTR_PACKET_MAX_SIZE];
	size_t packet_buf_used;
};

typedef enum xtr_result_e xtr_result_t;
enum xtr_result_e {
	XTR_OK = 0,
	// TODO: Have some actually useful errors!
	XTR_ERROR_MISC_FAILURE = 1,
};

typedef enum xtr_msgtype_e xtr_msgtype_t;
enum xtr_msgtype_e {
	XTR_MSGTYPE_FRAME_CONTROL_CURRENT_TIME = 0x0101,
	XTR_MSGTYPE_FRAME_CONTROL_FRAME_START = 0x0102,
	XTR_MSGTYPE_FRAME_CONTROL_FRAME_END = 0x0103,
	XTR_MSGTYPE_FRAME_CONTROL_ENGINE_TIME = 0x0104,

	XTR_MSGTYPE_CAMERA_CONTROL_CAMERA_SET = 0x0201,

	XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_DEALLOCATE = 0x0301,
	XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_ALLOCATE = 0x0302,
	XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_LOAD = 0x0303,
};

xtr_result_t xtr_connection_open(xtr_handle_t *xtr);
void xtr_connection_close(xtr_handle_t *xtr);

void xtr_frame_start(xtr_handle_t *xtr);
void xtr_frame_end(xtr_handle_t *xtr);
void xtr_engine_time(xtr_handle_t *xtr, double engine_now, double delta1_sec);

void xtr_camera_set(xtr_handle_t *xtr, int camera_idx, float *mat4_view, float *mat4_proj);

typedef enum xtr_buffer_type_e xtr_buffer_type_t;
enum xtr_buffer_type_e {
	XTR_BUFFER_TYPE_VERTEX_ATTRIBUTES = 0x01,
	XTR_BUFFER_TYPE_VERTEX_INDICES = 0x02,
};
typedef enum xtr_access_hint_e xtr_access_hint_t;
enum xtr_access_hint_e {
	XTR_ACCESS_HINT_NO_HINT = 0x00,
	XTR_ACCESS_HINT_DRAW_STREAMING = 0x01,
	XTR_ACCESS_HINT_DRAW_STATIC = 0x02,
	XTR_ACCESS_HINT_DRAW_DYNAMIC = 0x03,
};
void xtr_buffer_deallocate(xtr_handle_t *xtr, unsigned int buffer_idx);
void xtr_buffer_allocate(xtr_handle_t *xtr, unsigned int buffer_idx, unsigned int size, xtr_buffer_type_t buffer_type, xtr_access_hint_t access_hint);
void xtr_buffer_load(xtr_handle_t *xtr, unsigned int buffer_idx, unsigned int offset, size_t size, const void *data);
