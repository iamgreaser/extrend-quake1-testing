typedef uint8_t xtr_bool_t;
#define XTR_TRUE ((xtr_bool_t)1)
#define XTR_FALSE ((xtr_bool_t)0)

typedef int64_t xtr_time_usec_t;

// This is an opaque structure.
#define XTR_PACKET_MAX_SIZE 0x10000
//define XTR_PACKET_MAX_SIZE 255
typedef struct xtr_handle_s xtr_handle_t;
struct xtr_handle_s {
	// Child process
	pid_t pid_child;
	int fd_stdin_child;
	int fd_stdout_child;

	// File update notifications
	int inotify_fd;
	int inotify_watch_extrend;
	size_t inotify_msg_len;
	xtr_bool_t waiting_for_new_renderer;
	pid_t pid_new;
	int fd_stdin_new;
	int fd_stdout_new;

	// Time management
	xtr_time_usec_t init_time_usec;

	// Active frame management
	xtr_bool_t frame_started_bool;
	xtr_time_usec_t frame_started_at_usec;

	// Packet buffers
	size_t send_buf_used;
	size_t recv_buf_current_used;
	size_t recv_buf_new_used;

	// Actual buffers
	char inotify_msg_buf[1024]; // should be sizeof(struct inotify_event) + NAME_MAX + 1 but not everyone should need to pull in all the inotify stuff!
	uint8_t send_buf[XTR_PACKET_MAX_SIZE];
	uint8_t recv_buf_current[XTR_PACKET_MAX_SIZE];
	uint8_t recv_buf_new[XTR_PACKET_MAX_SIZE];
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
	XTR_MSGTYPE_FRAME_CONTROL_FRAME_END_AND_CONTINUE = 0x0105,

	XTR_MSGTYPE_CAMERA_CONTROL_CAMERA_SET = 0x0201,

	XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_DEALLOCATE = 0x0301,
	XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_ALLOCATE = 0x0302,
	XTR_MSGTYPE_BUFFER_CONTROL_BUFFER_LOAD = 0x0303,

	XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_DEALLOCATE = 0x0401,
	XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_ALLOCATE_2D = 0x0402,
	XTR_MSGTYPE_TEXTURE_CONTROL_TEXTURE_LOAD_2D = 0x0403,

	XTR_MSGTYPE_STATE_CONTROL_SHUTDOWN_REQUEST = 0x0501,
	XTR_MSGTYPE_STATE_CONTROL_STATE_DUMP_REQUEST = 0x0502,

	// Messages from renderer

	XTR_MSGTYPE_STATE_STATUS_EXPECTED_SHUTDOWN = 0x8501,
	XTR_MSGTYPE_STATE_STATUS_STATE_DUMP_START = 0x8502,
	XTR_MSGTYPE_STATE_STATUS_STATE_DUMP_END = 0x8503,
	XTR_MSGTYPE_STATE_STATUS_READY = 0x8504,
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
	XTR_BUFFER_TYPE_UNIFORM_BLOCK_INPUTS = 0x03,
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

typedef enum xtr_texture_data_type_e xtr_texture_data_type_t;
enum xtr_texture_data_type_e {
	XTR_TEXTURE_DATA_TYPE_R8 = 0x0008,
	XTR_TEXTURE_DATA_TYPE_R8_SNORM = 0x5301,
	XTR_TEXTURE_DATA_TYPE_RG8 = 0x0088,
	XTR_TEXTURE_DATA_TYPE_RG8_SNORM = 0x5302,
	XTR_TEXTURE_DATA_TYPE_RGB8 = 0x0888,
	XTR_TEXTURE_DATA_TYPE_RGB8_SNORM = 0x5303,
	XTR_TEXTURE_DATA_TYPE_RGB565 = 0x0565,
	XTR_TEXTURE_DATA_TYPE_RGBA4 = 0x4444,
	XTR_TEXTURE_DATA_TYPE_RGB5_A1 = 0x1555,
	XTR_TEXTURE_DATA_TYPE_RGBA8 = 0x8888,
	XTR_TEXTURE_DATA_TYPE_RGBA8_SNORM = 0x5304,
	XTR_TEXTURE_DATA_TYPE_RGB10_A2 = 0x2AAA,
	XTR_TEXTURE_DATA_TYPE_RGB10_A2UI = 0x2AAA,
	XTR_TEXTURE_DATA_TYPE_SRGB8 = 0x4303,
	XTR_TEXTURE_DATA_TYPE_SRGB8_ALPHA8 = 0x4304,
	XTR_TEXTURE_DATA_TYPE_R16F = 0x1401,
	XTR_TEXTURE_DATA_TYPE_RG16F = 0x1402,
	XTR_TEXTURE_DATA_TYPE_RGB16F = 0x1403,
	XTR_TEXTURE_DATA_TYPE_RGBA16F = 0x1404,
	XTR_TEXTURE_DATA_TYPE_R32F = 0x1501,
	XTR_TEXTURE_DATA_TYPE_RG32F = 0x1502,
	XTR_TEXTURE_DATA_TYPE_RGB32F = 0x1503,
	XTR_TEXTURE_DATA_TYPE_RGBA32F = 0x1504,
	XTR_TEXTURE_DATA_TYPE_R11F_G11F_B10F = 0x0BBA,
	XTR_TEXTURE_DATA_TYPE_RGB9_E5 = 0x5999,
	XTR_TEXTURE_DATA_TYPE_L8 = 0x0080,
	XTR_TEXTURE_DATA_TYPE_A8 = 0x8000,
	XTR_TEXTURE_DATA_TYPE_LA8 = 0x8080,
	XTR_TEXTURE_DATA_TYPE_R8I = 0x2301,
	XTR_TEXTURE_DATA_TYPE_R8UI = 0x3301,
	XTR_TEXTURE_DATA_TYPE_R16I = 0x2401,
	XTR_TEXTURE_DATA_TYPE_R16UI = 0x3401,
	XTR_TEXTURE_DATA_TYPE_R32I = 0x2501,
	XTR_TEXTURE_DATA_TYPE_R32UI = 0x3501,
	XTR_TEXTURE_DATA_TYPE_RG8I = 0x2302,
	XTR_TEXTURE_DATA_TYPE_RG8UI = 0x3302,
	XTR_TEXTURE_DATA_TYPE_RG16I = 0x2402,
	XTR_TEXTURE_DATA_TYPE_RG16UI = 0x3402,
	XTR_TEXTURE_DATA_TYPE_RG32I = 0x2502,
	XTR_TEXTURE_DATA_TYPE_RG32UI = 0x3502,
	XTR_TEXTURE_DATA_TYPE_RGB8I = 0x2303,
	XTR_TEXTURE_DATA_TYPE_RGB8UI = 0x3303,
	XTR_TEXTURE_DATA_TYPE_RGB16I = 0x2403,
	XTR_TEXTURE_DATA_TYPE_RGB16UI = 0x3403,
	XTR_TEXTURE_DATA_TYPE_RGB32I = 0x2503,
	XTR_TEXTURE_DATA_TYPE_RGB32UI = 0x3503,
	XTR_TEXTURE_DATA_TYPE_RGBA8I = 0x2304,
	XTR_TEXTURE_DATA_TYPE_RGBA8UI = 0x3304,
	XTR_TEXTURE_DATA_TYPE_RGBA16I = 0x2404,
	XTR_TEXTURE_DATA_TYPE_RGBA16UI = 0x3404,
	XTR_TEXTURE_DATA_TYPE_RGBA32I = 0x2504,
	XTR_TEXTURE_DATA_TYPE_RGBA32UI = 0x3504,
	XTR_TEXTURE_DATA_TYPE_DEPTH_COMPONENT16 = 0x0200,
	XTR_TEXTURE_DATA_TYPE_DEPTH_COMPONENT24 = 0x0300,
	XTR_TEXTURE_DATA_TYPE_DEPTH_COMPONENT32F = 0x0400,
	XTR_TEXTURE_DATA_TYPE_DEPTH24_STENCIL8 = 0x0310,
	XTR_TEXTURE_DATA_TYPE_DEPTH32F_STENCIL8 = 0x0410,
};
typedef enum xtr_texture_interpolation_e xtr_texture_interpolation_t;
enum xtr_texture_interpolation_e {
	XTR_TEXTURE_INTERPOLATION_NEAREST = 0x01,
	XTR_TEXTURE_INTERPOLATION_LINEAR = 0x02,
};
void xtr_texture_deallocate(xtr_handle_t *xtr, unsigned int texture_idx);
void xtr_texture_allocate_2d(xtr_handle_t *xtr, unsigned int texture_idx, xtr_texture_data_type_t data_type, xtr_texture_interpolation_t interpolation, unsigned int x_len, unsigned int y_len);
void xtr_texture_load_2d(xtr_handle_t *xtr, unsigned int texture_idx, unsigned int x_offset, unsigned int y_offset, unsigned int x_len, unsigned int y_len, size_t bytes_per_pixel, size_t size, const void *data);
