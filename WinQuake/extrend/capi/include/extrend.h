
typedef struct xtr_handle_s xtr_handle_t;
struct xtr_handle_s {
	int fd;
};

typedef enum xtr_result_e xtr_result_t;
enum xtr_result_e {
	XTR_OK = 0,
	// TODO: Have some actually useful errors!
	XTR_ERROR_MISC_FAILURE = 1,
};

xtr_result_t xtr_open(xtr_handle_t *xtr);
void xtr_close(xtr_handle_t *xtr);

