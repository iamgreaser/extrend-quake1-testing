// Shaders
void GLSL_Init(void);
void GLSL_DefaultShader(void);
void GLSL_UseShader(GLuint sprog);

extern GLenum sprog_dlight;
extern struct sprog_dlight_attribs_s {
	GLint i_std_vertex;
	GLint i_tc_main;
	GLint i_tc_lightmap;
	GLint i_light_style;
	GLint i_tc_main_bounds;
} sprog_dlight_attribs;
extern struct sprog_dlight_uniforms_s {
	GLint model_idx;
	GLint mat_proj;
	GLint mat_view;
	GLint realtime;
	GLint distortion_strength;
	GLint tex_main;
	GLint tex_lightmap;
} sprog_dlight_uniforms;
extern struct sprog_dlight_uniform_bindings_s {
	GLint u_model;
	GLint u_common;
} sprog_dlight_uniform_bindings;
extern GLuint vao_dlight;
extern GLuint vbo_dlight;
extern GLuint vbo_dlight_indices;
extern GLuint ubo_dlight_model;
#define MAX_UBO_MODELS 256
extern struct sprog_dlight_ubo_model_s {
	// these two are currently a hint to extrend prototype behaviour
	GLuint geom_offs;
	GLuint geom_len;
	GLuint _pad008[2];
	// and now we're aligned as per std140 layout
	GLfloat mat_model[4*4];
	// and we're still aligned as per std140 layout
} sprog_dlight_ubo_model_list[MAX_UBO_MODELS+1]; // allow for geom_len=0 terminator
extern size_t sprog_dlight_ubo_model_count;
extern GLuint ubo_dlight_common;
struct dlight_in_ubo_s {
	GLfloat pos[3];
	GLfloat radius;
};
extern struct sprog_dlight_ubo_common_s {
	GLfloat light_style_table[256][4];
	struct dlight_in_ubo_s dlights[MAX_DLIGHTS];
} sprog_dlight_ubo_common;
extern GLuint ubo_dlight_model;

extern GLenum sprog_aliasmodel;
extern struct sprog_aliasmodel_attribs_s {
	GLint i_std_vertex;
	GLint i_color;
	GLint i_tc_main;
	GLint i_tc_main_bounds;
} sprog_aliasmodel_attribs;
extern struct sprog_aliasmodel_uniforms_s {
	GLint mat_proj;
	GLint mat_view;
	GLint mat_model;
	GLint tex_main;
} sprog_aliasmodel_uniforms;
extern GLuint vao_aliasmodel;
extern GLuint vbo_aliasmodel;
struct sprog_aliasmodel_va_s {
	float v[3];
	float c;
	float tc[2];
	float tc_main_bounds[4];
};

extern GLenum sprog_corona;
extern struct sprog_corona_attribs_s {
	GLint i_std_vertex;
	GLint i_voffs;
	GLint i_color;
} sprog_corona_attribs;
extern struct sprog_corona_uniforms_s {
	GLint mat_proj;
	GLint mat_view;
} sprog_corona_uniforms;
extern GLuint vao_corona;
extern GLuint vbo_corona;
struct sprog_corona_va_s {
	float v[3];
	float voffs[3];
	float c;
};
#define MAX_CORONA_TRIS 16
extern struct sprog_corona_va_s va_corona[3*MAX_CORONA_TRIS];

extern GLenum sprog_water;
extern struct sprog_water_attribs_s {
	GLint i_std_vertex;
	GLint i_tc_main;
	GLint i_tc_main_bounds;
} sprog_water_attribs;
extern struct sprog_water_uniforms_s {
	GLint mat_proj;
	GLint mat_view;
	GLint mat_model;
	GLint realtime;
	GLint tex_main;
	GLint light_scale;
} sprog_water_uniforms;

extern GLenum sprog_sky;
extern struct sprog_sky_attribs_s {
	GLint i_std_vertex;
} sprog_sky_attribs;
extern struct sprog_sky_uniforms_s {
	GLint mat_proj;
	GLint mat_view;
	GLint mat_model;
	GLint r_origin;
	GLint realtime;
	GLint tex_main;
} sprog_sky_uniforms;

extern GLenum sprog_2dtex;
extern struct sprog_2dtex_attribs_s {
	GLint i_std_vertex;
	GLint i_tc;
} sprog_2dtex_attribs;
extern struct sprog_2dtex_uniforms_s {
	GLint mat_proj;
	GLint tex_main;
	GLint color;
} sprog_2dtex_uniforms;
extern GLuint vao_2dtex;
extern GLuint vbo_2dtex;
extern float va_2dtex[4][4];

extern GLenum sprog_3dtex;
extern struct sprog_3dtex_attribs_s {
	GLint i_std_vertex;
	GLint i_tc;
	GLint i_tc_main_bounds;
} sprog_3dtex_attribs;
extern struct sprog_3dtex_uniforms_s {
	GLint mat_proj;
	GLint mat_view;
	GLint tex_main;
} sprog_3dtex_uniforms;
extern GLuint vao_3dtex;
extern GLuint vbo_3dtex;
extern float va_3dtex[4][9];

extern GLenum sprog_2dflat;
extern struct sprog_2dflat_attribs_s {
	GLint i_std_vertex;
} sprog_2dflat_attribs;
extern struct sprog_2dflat_uniforms_s {
	GLint mat_proj;
	GLint color;
} sprog_2dflat_uniforms;
extern GLuint vao_2dflat;
extern GLuint vbo_2dflat;
extern float va_2dflat[4][2];

extern GLenum sprog_part;
extern struct sprog_part_attribs_s {
	GLint i_starttime;
	GLint i_deadtime;
	GLint i_org0;
	GLint i_vel0;
	GLint i_grav;
	GLint i_explode;
	GLint i_rampoffs;
	GLint i_rampspeed;
	GLint i_color;
	GLint i_tc;
} sprog_part_attribs;
extern struct sprog_part_uniforms_s {
	GLint mat_proj;
	GLint mat_view;
	GLint realtime;
	GLint tex_main;
	GLint tex_ramptable;
} sprog_part_uniforms;
extern GLuint vao_part;
extern GLuint vbo_part;
extern GLuint tex_ramptable;
