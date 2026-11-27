// Shaders system for handling dynamic lighting.

#include "quakedef.h"

GLuint GLSL_CreateShaderProgram(const char *name, const char *v_code, const char *f_code);

GLenum sprog_dlight;
struct sprog_dlight_attribs_s sprog_dlight_attribs;
struct sprog_dlight_uniforms_s sprog_dlight_uniforms;
struct sprog_dlight_uniform_bindings_s sprog_dlight_uniform_bindings;
GLuint vao_dlight = 0;
GLuint vbo_dlight = 0;
GLuint vbo_dlight_indices = 0;
GLuint ubo_dlight_model = 0;
struct sprog_dlight_ubo_model_s sprog_dlight_ubo_model_list[MAX_MODELS+1];
size_t sprog_dlight_ubo_model_count = 0;
GLuint ubo_dlight_common = 0;
struct sprog_dlight_ubo_common_s sprog_dlight_ubo_common;

GLenum sprog_aliasmodel;
struct sprog_aliasmodel_attribs_s sprog_aliasmodel_attribs;
struct sprog_aliasmodel_uniforms_s sprog_aliasmodel_uniforms;
GLuint vao_aliasmodel = 0;
GLuint vbo_aliasmodel = 0;

GLenum sprog_corona;
struct sprog_corona_attribs_s sprog_corona_attribs;
struct sprog_corona_uniforms_s sprog_corona_uniforms;
GLuint vao_corona = 0;
GLuint vbo_corona = 0;
struct sprog_corona_va_s va_corona[3*MAX_CORONA_TRIS];

GLenum sprog_water;
struct sprog_water_attribs_s sprog_water_attribs;
struct sprog_water_uniforms_s sprog_water_uniforms;
GLuint kludge_vao_water = 0;
GLuint kludge_vbo_water = 0;

GLenum sprog_sky;
struct sprog_sky_attribs_s sprog_sky_attribs;
struct sprog_sky_uniforms_s sprog_sky_uniforms;
GLuint kludge_vao_sky = 0;
GLuint kludge_vbo_sky = 0;

GLenum sprog_2dtex;
struct sprog_2dtex_attribs_s sprog_2dtex_attribs;
struct sprog_2dtex_uniforms_s sprog_2dtex_uniforms;
GLuint vao_2dtex = 0;
GLuint vbo_2dtex = 0;
float va_2dtex[4][4];

GLenum sprog_3dtex;
struct sprog_3dtex_attribs_s sprog_3dtex_attribs;
struct sprog_3dtex_uniforms_s sprog_3dtex_uniforms;
GLuint vao_3dtex = 0;
GLuint vbo_3dtex = 0;
float va_3dtex[4][9];

GLenum sprog_2dflat;
struct sprog_2dflat_attribs_s sprog_2dflat_attribs;
struct sprog_2dflat_uniforms_s sprog_2dflat_uniforms;
GLuint vao_2dflat = 0;
GLuint vbo_2dflat = 0;
float va_2dflat[4][2];

GLenum sprog_part;
struct sprog_part_attribs_s sprog_part_attribs;
struct sprog_part_uniforms_s sprog_part_uniforms;
GLuint vao_part = 0;
GLuint vbo_part = 0;
glparticlevert_t va_part[3*MAX_PARTICLES];
static int ramp1[8] = {0x6f, 0x6d, 0x6b, 0x69, 0x67, 0x65, 0x63, 0x61};
static int ramp2[8] = {0x6f, 0x6e, 0x6d, 0x6c, 0x6b, 0x6a, 0x68, 0x66};
static int ramp3[8] = {0x6d, 0x6b, 6, 5, 4, 3};
static float ramptable[8+1+8+1+6+1][3];
GLuint tex_ramptable = 0;

static int u_tex_main_2[2] = {0, 1};
// forcing GL 3.2+ shaders for now to avoid deprecated crap
void GLSL_Init(void) {
	byte *color;
	int i, j;

	sprog_dlight = GLSL_CreateShaderProgram(
		"dlight",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"uniform highp uint model_idx;\n"
		"uniform float realtime;\n"
		"uniform float distortion_strength;\n"
		"struct dlight_t {\n"
		"  highp vec4 pos_and_radius;\n"
		"};\n"
		"uniform u_common {\n"
		"  float light_style_table[256];\n"
		"  dlight_t dlights[32];\n"
		"};\n"
		"struct model_t {\n"
		"  int geom_offs, geom_len, _pad008, _pad00C;\n"
		"  mat4 mat_model;\n"
		"};\n"
		"uniform u_model {\n"
		"  model_t per_model[256];\n"
		"};\n"
		"in vec3 i_std_vertex;\n"
		"in vec2 i_tc_main;\n"
		"in vec2 i_tc_lightmap;\n"
		"in uvec4 i_light_style;\n"
		"in vec4 i_tc_main_bounds;\n"
		"out vec2 v_tc_main;\n"
		"out vec2 v_tc_lightmap;\n"
		"flat out vec4 v_light_scale;\n"
		"flat out vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  vec4 v = vec4(i_std_vertex, 1.0);\n"
		"  v.xy += vec2(\n"
		"    distortion_strength*sin(v.y*0.05+realtime)*sin(v.z*0.05+realtime),\n"
		"    distortion_strength*sin(v.x*0.05+realtime)*sin(v.z*0.05+realtime));\n"
		"  gl_Position = mat_proj * mat_view * per_model[model_idx].mat_model * v;\n"
		"  v_light_scale = vec4(\n"
		"    light_style_table[i_light_style[0]],\n"
		"    light_style_table[i_light_style[1]],\n"
		"    light_style_table[i_light_style[2]],\n"
		"    light_style_table[i_light_style[3]]);\n"
		"  v_tc_main = i_tc_main;\n"
		"  v_tc_lightmap = i_tc_lightmap;\n"
		"  v_tc_main_bounds = i_tc_main_bounds;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main;\n"
		"uniform sampler2D tex_lightmap;\n"
		"struct dlight_t {\n"
		"  highp vec4 pos_and_radius;\n"
		"};\n"
		"uniform u_common {\n"
		"  float light_style_table[256];\n"
		"  dlight_t dlights[32];\n"
		"};\n"
		"in vec2 v_tc_main;\n"
		"in vec2 v_tc_lightmap;\n"
		"flat in vec4 v_light_scale;\n"
		"flat in vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  vec2 tbox = v_tc_main_bounds.zw;\n"
		"  vec2 toffs = v_tc_main_bounds.xy;\n"
		"  vec2 tstep = 1.0/(tbox*vec2(textureSize(tex_main, 0)));\n"
		"  highp vec2 tc = v_tc_main; // Currently needs to be highp, otherwise it looks bad\n"
		"  // Offset by a texel to get rid of the cracks when wrapping\n"
		"  tc -= 1.0*tstep;\n"
		"  tc = mod(tc + 1.0, 1.0);\n"
		"  tc += 1.0*tstep;\n"
		"  tc = (tc * tbox) + toffs;\n"
		"  vec4 t_main = texture(tex_main, tc);\n"
		"  float t_light = min(1.0, dot(texture(tex_lightmap, v_tc_lightmap), v_light_scale));\n"
		"  gl_FragColor = t_main * vec4(vec3(t_light), 1.0);\n"
		"}\n"
		);

	sprog_dlight_attribs.i_std_vertex = glGetAttribLocation(sprog_dlight, "i_std_vertex");
	sprog_dlight_attribs.i_tc_main = glGetAttribLocation(sprog_dlight, "i_tc_main");
	sprog_dlight_attribs.i_tc_lightmap = glGetAttribLocation(sprog_dlight, "i_tc_lightmap");
	sprog_dlight_attribs.i_light_style = glGetAttribLocation(sprog_dlight, "i_light_style");
	sprog_dlight_attribs.i_tc_main_bounds = glGetAttribLocation(sprog_dlight, "i_tc_main_bounds");

	sprog_dlight_uniforms.model_idx = glGetUniformLocation(sprog_dlight, "model_idx");
	sprog_dlight_uniforms.mat_proj = glGetUniformLocation(sprog_dlight, "mat_proj");
	sprog_dlight_uniforms.mat_view = glGetUniformLocation(sprog_dlight, "mat_view");
	sprog_dlight_uniforms.realtime = glGetUniformLocation(sprog_dlight, "realtime");
	sprog_dlight_uniforms.distortion_strength = glGetUniformLocation(sprog_dlight, "distortion_strength");
	sprog_dlight_uniforms.tex_main = glGetUniformLocation(sprog_dlight, "tex_main");
	sprog_dlight_uniforms.tex_lightmap = glGetUniformLocation(sprog_dlight, "tex_lightmap");

	sprog_dlight_uniform_bindings.u_common = glGetUniformBlockIndex(sprog_dlight, "u_common");
	sprog_dlight_uniform_bindings.u_model = glGetUniformBlockIndex(sprog_dlight, "u_model");
	glUniformBlockBinding(sprog_dlight, sprog_dlight_uniform_bindings.u_common, sprog_dlight_uniform_bindings.u_common);
	glUniformBlockBinding(sprog_dlight, sprog_dlight_uniform_bindings.u_model, sprog_dlight_uniform_bindings.u_model);

	GLSL_UseShader(sprog_dlight);
	glGenVertexArrays(1, &vao_dlight);
	glGenBuffers(1, &vbo_dlight);
	glGenBuffers(1, &ubo_dlight_model);
	glGenBuffers(1, &ubo_dlight_common);
	glBindVertexArray(vao_dlight);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_dlight);
	glVertexAttribPointer(sprog_dlight_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->v));
	glVertexAttribPointer(sprog_dlight_attribs.i_tc_main, 2, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc[0]));
	glVertexAttribPointer(sprog_dlight_attribs.i_tc_lightmap, 2, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc[1]));
	glVertexAttribIPointer(sprog_dlight_attribs.i_light_style, 4, GL_UNSIGNED_INT, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->style));
	glVertexAttribPointer(sprog_dlight_attribs.i_tc_main_bounds, 4, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc_main_bounds));
	glBindBuffer(GL_ARRAY_BUFFER, 0);

	// Preallocate, I get lag spikes when I try to stream
	glBindBuffer(GL_UNIFORM_BUFFER, ubo_dlight_model);
	xtr_buffer_allocate(&base_xtr, 4, sizeof(sprog_dlight_ubo_model_list), XTR_BUFFER_TYPE_UNIFORM_BLOCK_INPUTS, XTR_ACCESS_HINT_DRAW_DYNAMIC);
	glBufferData(GL_UNIFORM_BUFFER, sizeof(sprog_dlight_ubo_model_list), NULL, GL_DYNAMIC_DRAW);
	glBindBuffer(GL_UNIFORM_BUFFER, 0);

	glBindBuffer(GL_UNIFORM_BUFFER, ubo_dlight_common);
	xtr_buffer_allocate(&base_xtr, 5, sizeof(sprog_dlight_ubo_common), XTR_BUFFER_TYPE_UNIFORM_BLOCK_INPUTS, XTR_ACCESS_HINT_DRAW_DYNAMIC);
	glBufferData(GL_UNIFORM_BUFFER, sizeof(sprog_dlight_ubo_common), NULL, GL_DYNAMIC_DRAW);
	glBindBuffer(GL_UNIFORM_BUFFER, 0);

	glEnableVertexAttribArray(sprog_dlight_attribs.i_std_vertex);
	glEnableVertexAttribArray(sprog_dlight_attribs.i_tc_main);
	glEnableVertexAttribArray(sprog_dlight_attribs.i_tc_lightmap);
	glEnableVertexAttribArray(sprog_dlight_attribs.i_light_style);
	glEnableVertexAttribArray(sprog_dlight_attribs.i_tc_main_bounds);
	glUniform1i(sprog_dlight_uniforms.tex_main, 0);
	glUniform1i(sprog_dlight_uniforms.tex_lightmap, 1);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	sprog_aliasmodel = GLSL_CreateShaderProgram(
		"aliasmodel",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"uniform mat4 mat_model;\n"
		"in vec4 i_std_vertex;\n"
		"in float i_color;\n"
		"in vec2 i_tc_main;\n"
		"in vec4 i_tc_main_bounds;\n"
		"out float v_color;\n"
		"out vec2 v_tc_main;\n"
		"flat out vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  gl_Position = mat_proj * mat_view * mat_model * i_std_vertex;\n"
		"  v_color = i_color;\n"
		"  v_tc_main = i_tc_main;\n"
		"  v_tc_main_bounds = i_tc_main_bounds;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main;\n"
		"in vec2 v_tc_main;\n"
		"in float v_color;\n"
		"flat in vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  vec4 t_main = texture(tex_main, mod(v_tc_main, vec2(1.0)) * v_tc_main_bounds.zw + v_tc_main_bounds.xy);\n"
		"  gl_FragColor = t_main * vec4(vec3(v_color), 1.0);\n"
		"}\n"
		);

	sprog_aliasmodel_attribs.i_std_vertex = glGetAttribLocation(sprog_aliasmodel, "i_std_vertex");
	sprog_aliasmodel_attribs.i_color = glGetAttribLocation(sprog_aliasmodel, "i_color");
	sprog_aliasmodel_attribs.i_tc_main = glGetAttribLocation(sprog_aliasmodel, "i_tc_main");
	sprog_aliasmodel_attribs.i_tc_main_bounds = glGetAttribLocation(sprog_aliasmodel, "i_tc_main_bounds");

	sprog_aliasmodel_uniforms.mat_proj = glGetUniformLocation(sprog_aliasmodel, "mat_proj");
	sprog_aliasmodel_uniforms.mat_view = glGetUniformLocation(sprog_aliasmodel, "mat_view");
	sprog_aliasmodel_uniforms.mat_model = glGetUniformLocation(sprog_aliasmodel, "mat_model");
	sprog_aliasmodel_uniforms.tex_main = glGetUniformLocation(sprog_aliasmodel, "tex_main");

	GLSL_UseShader(sprog_aliasmodel);
	glGenVertexArrays(1, &vao_aliasmodel);
	glGenBuffers(1, &vbo_aliasmodel);
	glBindVertexArray(vao_aliasmodel);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_aliasmodel);
	glVertexAttribPointer(sprog_aliasmodel_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, sizeof(struct sprog_aliasmodel_va_s), (void *)&(((struct sprog_aliasmodel_va_s *)0)->v));
	glVertexAttribPointer(sprog_aliasmodel_attribs.i_color, 1, GL_FLOAT, GL_FALSE, sizeof(struct sprog_aliasmodel_va_s), (void *)&(((struct sprog_aliasmodel_va_s *)0)->c));
	glVertexAttribPointer(sprog_aliasmodel_attribs.i_tc_main, 2, GL_FLOAT, GL_FALSE, sizeof(struct sprog_aliasmodel_va_s), (void *)&(((struct sprog_aliasmodel_va_s *)0)->tc));
	glVertexAttribPointer(sprog_aliasmodel_attribs.i_tc_main_bounds, 4, GL_FLOAT, GL_FALSE, sizeof(struct sprog_aliasmodel_va_s), (void *)&(((struct sprog_aliasmodel_va_s *)0)->tc_main_bounds));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_aliasmodel_attribs.i_std_vertex);
	glEnableVertexAttribArray(sprog_aliasmodel_attribs.i_color);
	glEnableVertexAttribArray(sprog_aliasmodel_attribs.i_tc_main);
	glEnableVertexAttribArray(sprog_aliasmodel_attribs.i_tc_main_bounds);
	glUniform1i(sprog_aliasmodel_uniforms.tex_main, 0);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	sprog_corona = GLSL_CreateShaderProgram(
		"corona",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"in vec4 i_std_vertex;\n"
		"in vec3 i_voffs;\n"
		"in float i_color;\n"
		"out float v_color;\n"
		"void main() {\n"
		"  gl_Position = mat_proj * ((mat_view * i_std_vertex) + vec4(i_voffs, 0.0));\n"
		"  v_color = i_color;\n"
		"}\n"
		,
	// Fragment
		"in float v_color;\n"
		"void main() {\n"
		"  gl_FragColor = vec4(vec3(0.2, 0.1, 0.0) * v_color, 1.0);\n"
		"}\n"
		);

	sprog_corona_attribs.i_std_vertex = glGetAttribLocation(sprog_corona, "i_std_vertex");
	sprog_corona_attribs.i_voffs = glGetAttribLocation(sprog_corona, "i_voffs");
	sprog_corona_attribs.i_color = glGetAttribLocation(sprog_corona, "i_color");

	sprog_corona_uniforms.mat_proj = glGetUniformLocation(sprog_corona, "mat_proj");
	sprog_corona_uniforms.mat_view = glGetUniformLocation(sprog_corona, "mat_view");

	GLSL_UseShader(sprog_corona);
	glGenVertexArrays(1, &vao_corona);
	glGenBuffers(1, &vbo_corona);
	glBindVertexArray(vao_corona);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_corona);
	glBufferData(GL_ARRAY_BUFFER, sizeof(va_corona), NULL, GL_STREAM_DRAW);
	glVertexAttribPointer(sprog_corona_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, sizeof(struct sprog_corona_va_s), (void *)&(((struct sprog_corona_va_s *)0)->v));
	glVertexAttribPointer(sprog_corona_attribs.i_voffs, 3, GL_FLOAT, GL_FALSE, sizeof(struct sprog_corona_va_s), (void *)&(((struct sprog_corona_va_s *)0)->voffs));
	glVertexAttribPointer(sprog_corona_attribs.i_color, 1, GL_FLOAT, GL_FALSE, sizeof(struct sprog_corona_va_s), (void *)&(((struct sprog_corona_va_s *)0)->c));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_corona_attribs.i_std_vertex);
	glEnableVertexAttribArray(sprog_corona_attribs.i_voffs);
	glEnableVertexAttribArray(sprog_corona_attribs.i_color);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	// The original vertex code used an amplitude of 8.
	// It looks horrible in the fragment shader, so I've taken the square root which looks much better. --GM
	sprog_water = GLSL_CreateShaderProgram(
		"water",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"uniform mat4 mat_model;\n"
		"in vec4 i_std_vertex;\n"
		"in vec2 i_tc_main;\n"
		"in vec4 i_tc_main_bounds;\n"
		"out vec2 v_tc_main;\n"
		"flat out vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  gl_Position = mat_proj * mat_view * mat_model * i_std_vertex;\n"
		"  v_tc_main = i_tc_main;\n"
		"  v_tc_main_bounds = i_tc_main_bounds;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main;\n"
		"uniform float realtime;\n"
		"in vec2 v_tc_main;\n"
		"flat in vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  vec2 tc = v_tc_main;\n"
		"  tc += vec2(\n"
		"    sin(tc.y*0.125+realtime),\n"
		"    sin(tc.x*0.125+realtime))*2.82;\n"
		"  tc /= 64.0;\n"
		"  tc = mod(tc, vec2(1.0)) * v_tc_main_bounds.zw + v_tc_main_bounds.xy;\n"
		"  vec4 t_main = texture(tex_main, tc);\n"
		"  gl_FragColor = t_main;\n"
		"}\n"
		);

	sprog_water_attribs.i_std_vertex = glGetAttribLocation(sprog_water, "i_std_vertex");
	sprog_water_attribs.i_tc_main = glGetAttribLocation(sprog_water, "i_tc_main");
	sprog_water_attribs.i_tc_main_bounds = glGetAttribLocation(sprog_water, "i_tc_main_bounds");

	sprog_water_uniforms.mat_proj = glGetUniformLocation(sprog_water, "mat_proj");
	sprog_water_uniforms.mat_view = glGetUniformLocation(sprog_water, "mat_view");
	sprog_water_uniforms.mat_model = glGetUniformLocation(sprog_water, "mat_model");
	sprog_water_uniforms.realtime = glGetUniformLocation(sprog_water, "realtime");
	sprog_water_uniforms.tex_main = glGetUniformLocation(sprog_water, "tex_main");

	GLSL_UseShader(sprog_water);
	glGenVertexArrays(1, &kludge_vao_water);
	glGenBuffers(1, &kludge_vbo_water);
	glBindVertexArray(kludge_vao_water);
	glBindBuffer(GL_ARRAY_BUFFER, kludge_vbo_water);
	glVertexAttribPointer(sprog_water_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->v));
	glVertexAttribPointer(sprog_water_attribs.i_tc_main, 2, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc[0]));
	glVertexAttribPointer(sprog_water_attribs.i_tc_main_bounds, 4, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc_main_bounds));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_water_attribs.i_std_vertex);
	glEnableVertexAttribArray(sprog_water_attribs.i_tc_main);
	glEnableVertexAttribArray(sprog_water_attribs.i_tc_main_bounds);
	glUniform1i(sprog_water_uniforms.tex_main, 0);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	sprog_sky = GLSL_CreateShaderProgram(
		"sky",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"uniform mat4 mat_model;\n"
		"uniform vec3 r_origin;\n"
		"uniform float realtime;\n"
		"in vec4 i_std_vertex;\n"
		"out vec3 v_dir;\n"
		"out vec2 v_distort;\n"
		"void main() {\n"
		"  vec3 dir = i_std_vertex.xyz - r_origin;\n"
		"  dir.z *= 3.0; // flatten the sphere\n"
		"  v_distort = vec2(\n"
		"    mod(realtime*8.0, 128.0),\n"
		"    mod(realtime*16.0, 128.0));\n"
		"  dir /= 8192.0; // prevent the sky from going into infinity when using 16-bit half-floats\n"
		"  v_dir = dir;\n"
		"  gl_Position = mat_proj * mat_view * mat_model * i_std_vertex;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main[2];\n"
		"in vec3 v_dir;\n"
		"in vec2 v_distort;\n"
		"void main() {\n"
		"  vec3 dir = 6.0*63.0*normalize(v_dir);\n"
		"  vec2 tc_main0 = vec2(v_distort.x + dir.xy)/128.0;\n"
		"  vec2 tc_main1 = vec2(v_distort.y + dir.xy)/128.0;\n"
		"  vec4 t_main0 = texture(tex_main[0], tc_main0);\n"
		"  vec4 t_main1 = texture(tex_main[1], tc_main1);\n"
		"  gl_FragColor = mix(t_main0, t_main1, t_main1.a);\n"
		"}\n"
	);

	sprog_sky_attribs.i_std_vertex = glGetAttribLocation(sprog_sky, "i_std_vertex");

	sprog_sky_uniforms.mat_proj = glGetUniformLocation(sprog_sky, "mat_proj");
	sprog_sky_uniforms.mat_view = glGetUniformLocation(sprog_sky, "mat_view");
	sprog_sky_uniforms.mat_model = glGetUniformLocation(sprog_sky, "mat_model");
	sprog_sky_uniforms.r_origin = glGetUniformLocation(sprog_sky, "r_origin");
	sprog_sky_uniforms.realtime = glGetUniformLocation(sprog_sky, "realtime");
	sprog_sky_uniforms.tex_main = glGetUniformLocation(sprog_sky, "tex_main");

	GLSL_UseShader(sprog_sky);
	glGenVertexArrays(1, &kludge_vao_sky);
	glGenBuffers(1, &kludge_vbo_sky);
	glBindVertexArray(kludge_vao_sky);
	glBindBuffer(GL_ARRAY_BUFFER, kludge_vbo_sky);
	glVertexAttribPointer(sprog_sky_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->v));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_sky_attribs.i_std_vertex);
	glUniform1iv(sprog_sky_uniforms.tex_main, 2, u_tex_main_2);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	sprog_2dtex = GLSL_CreateShaderProgram(
		"2dtex",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"in vec4 i_std_vertex;\n"
		"in vec2 i_tc;\n"
		"out vec2 v_tc;\n"
		"void main() {\n"
		"  gl_Position = mat_proj * i_std_vertex;\n"
		"  v_tc = i_tc;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main;\n"
		"uniform vec4 color;\n"
		"in vec2 v_tc;\n"
		"void main() {\n"
		"  vec4 t_main = texture(tex_main, v_tc);\n"
		"  gl_FragColor = t_main * color;\n"
		"}\n"
		);

	sprog_2dtex_attribs.i_std_vertex = glGetAttribLocation(sprog_2dtex, "i_std_vertex");
	sprog_2dtex_attribs.i_tc = glGetAttribLocation(sprog_2dtex, "i_tc");

	sprog_2dtex_uniforms.mat_proj = glGetUniformLocation(sprog_2dtex, "mat_proj");
	sprog_2dtex_uniforms.tex_main = glGetUniformLocation(sprog_2dtex, "tex_main");
	sprog_2dtex_uniforms.color = glGetUniformLocation(sprog_2dtex, "color");

	glGenVertexArrays(1, &vao_2dtex);
	glGenBuffers(1, &vbo_2dtex);
	glBindVertexArray(vao_2dtex);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_2dtex);
	glVertexAttribPointer(sprog_2dtex_attribs.i_std_vertex, 2, GL_FLOAT, GL_FALSE, sizeof(va_2dtex[0]), (void *)(sizeof(float)*0));
	glVertexAttribPointer(sprog_2dtex_attribs.i_tc, 2, GL_FLOAT, GL_FALSE, sizeof(va_2dtex[0]), (void *)(sizeof(float)*2));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_2dtex_attribs.i_std_vertex);
	glEnableVertexAttribArray(sprog_2dtex_attribs.i_tc);

	glBindVertexArray(0);

	sprog_3dtex = GLSL_CreateShaderProgram(
		"3dtex",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"in vec4 i_std_vertex;\n"
		"in vec2 i_tc;\n"
		"in vec4 i_tc_main_bounds;\n"
		"out vec2 v_tc;\n"
		"flat out vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  gl_Position = mat_proj * mat_view * i_std_vertex;\n"
		"  v_tc = i_tc;\n"
		"  v_tc_main_bounds = i_tc_main_bounds;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main;\n"
		"in vec2 v_tc;\n"
		"flat in vec4 v_tc_main_bounds;\n"
		"void main() {\n"
		"  vec4 c = texture(tex_main, mod(v_tc, vec2(1.0)) * v_tc_main_bounds.zw + v_tc_main_bounds.xy);\n"
		"  if (c.a <= 0.666) { discard; return; }\n"
		"  gl_FragColor = c;\n"
		"}\n"
		);

	sprog_3dtex_attribs.i_std_vertex = glGetAttribLocation(sprog_3dtex, "i_std_vertex");
	sprog_3dtex_attribs.i_tc = glGetAttribLocation(sprog_3dtex, "i_tc");
	sprog_3dtex_attribs.i_tc_main_bounds = glGetAttribLocation(sprog_3dtex, "i_tc_main_bounds");

	sprog_3dtex_uniforms.mat_proj = glGetUniformLocation(sprog_3dtex, "mat_proj");
	sprog_3dtex_uniforms.mat_view = glGetUniformLocation(sprog_3dtex, "mat_view");
	sprog_3dtex_uniforms.tex_main = glGetUniformLocation(sprog_3dtex, "tex_main");

	GLSL_UseShader(sprog_3dtex);
	glGenVertexArrays(1, &vao_3dtex);
	glGenBuffers(1, &vbo_3dtex);
	glBindVertexArray(vao_3dtex);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_3dtex);
	glVertexAttribPointer(sprog_3dtex_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, sizeof(va_3dtex[0]), (void *)(sizeof(float)*0));
	glVertexAttribPointer(sprog_3dtex_attribs.i_tc, 2, GL_FLOAT, GL_FALSE, sizeof(va_3dtex[0]), (void *)(sizeof(float)*3));
	glVertexAttribPointer(sprog_3dtex_attribs.i_tc_main_bounds, 4, GL_FLOAT, GL_FALSE, sizeof(va_3dtex[0]), (void *)(sizeof(float)*5));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_3dtex_attribs.i_std_vertex);
	glEnableVertexAttribArray(sprog_3dtex_attribs.i_tc);
	glEnableVertexAttribArray(sprog_3dtex_attribs.i_tc_main_bounds);
	glUniform1i(sprog_3dtex_uniforms.tex_main, 0);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	sprog_2dflat = GLSL_CreateShaderProgram(
		"2dflat",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"in vec4 i_std_vertex;\n"
		"void main() {\n"
		"  gl_Position = mat_proj * i_std_vertex;\n"
		"}\n"
		,
	// Fragment
		"uniform vec4 color;\n"
		"void main() {\n"
		"  gl_FragColor = color;\n"
		"}\n"
		);

	sprog_2dflat_attribs.i_std_vertex = glGetAttribLocation(sprog_2dflat, "i_std_vertex");

	sprog_2dflat_uniforms.mat_proj = glGetUniformLocation(sprog_2dflat, "mat_proj");
	sprog_2dflat_uniforms.color = glGetUniformLocation(sprog_2dflat, "color");

	GLSL_UseShader(sprog_2dflat);
	glGenVertexArrays(1, &vao_2dflat);
	glGenBuffers(1, &vbo_2dflat);
	glBindVertexArray(vao_2dflat);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_2dflat);
	glVertexAttribPointer(sprog_2dflat_attribs.i_std_vertex, 2, GL_FLOAT, GL_FALSE, sizeof(va_2dflat[0]), (void *)(sizeof(float)*0));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_2dflat_attribs.i_std_vertex);

	glBindVertexArray(0);
	GLSL_DefaultShader();

	// NOTE: Actual formula for velocity changes is:
	//   v += v*explode*dt;
	//   v += grav*dt;
	// which is:
	//   v <- (v + v*explode*dt)*dt;
	// This is an extremely rough approximation and has not been compared against the actual solution.
	sprog_part = GLSL_CreateShaderProgram(
		"part",
	// Vertex
		"uniform mat4 mat_proj;\n"
		"uniform mat4 mat_view;\n"
		"uniform sampler2D tex_ramptable;\n"
		"uniform float realtime;\n"
		"in float i_starttime;\n"
		"in vec3 i_org0;\n"
		"in vec3 i_vel0;\n"
		"in float i_grav;\n"
		"in float i_explode;\n"
		"in float i_rampoffs;\n"
		"in float i_rampspeed;\n"
		"in vec3 i_color;\n"
		"in vec2 i_tc;\n"
		"in float i_deadtime;\n"
		"out vec3 v_color;\n"
		"out vec2 v_tc;\n"
		"void main() {\n"
		"  float dt = (realtime - i_starttime);\n"
		"  if (realtime < i_starttime || realtime > i_deadtime) {\n"
		"    gl_Position = vec4(0.0, 2.0, 2.0, 1.0);\n"
		"  } else {\n"
		"    vec3 pos = i_org0 + exp(dt*i_explode)*dt*(i_vel0 + vec3(0.0, 0.0, i_grav)*dt/2.0);\n"
		"    vec4 spos = mat_view * vec4(pos, 1.0);\n"
		"    spos.xy += vec2(i_tc.x, -i_tc.y) * 3.0;\n"
		"    gl_Position = mat_proj * spos;\n"
		"  }\n"
		"  v_color = (i_rampspeed == 0.0 ? i_color : texture(tex_ramptable, vec2(floor(i_rampoffs + i_rampspeed*dt)/float(8+1+8+1+6+1))).rgb);\n"
		"  v_tc = i_tc;\n"
		"}\n"
		,
	// Fragment
		"uniform sampler2D tex_main;\n"
		"in vec3 v_color;\n"
		"in vec2 v_tc;\n"
		"void main() {\n"
		"  vec4 c = texture(tex_main, v_tc) * vec4(v_color, 1.0);\n"
		"  if (c.a <= 0.666) { discard; return; }\n"
		"  gl_FragColor = c;\n"
		"}\n"
		);

	sprog_part_attribs.i_starttime = glGetAttribLocation(sprog_part, "i_starttime");
	sprog_part_attribs.i_deadtime = glGetAttribLocation(sprog_part, "i_deadtime");
	sprog_part_attribs.i_org0 = glGetAttribLocation(sprog_part, "i_org0");
	sprog_part_attribs.i_vel0 = glGetAttribLocation(sprog_part, "i_vel0");
	sprog_part_attribs.i_grav = glGetAttribLocation(sprog_part, "i_grav");
	sprog_part_attribs.i_explode = glGetAttribLocation(sprog_part, "i_explode");
	sprog_part_attribs.i_rampoffs = glGetAttribLocation(sprog_part, "i_rampoffs");
	sprog_part_attribs.i_rampspeed = glGetAttribLocation(sprog_part, "i_rampspeed");
	sprog_part_attribs.i_color = glGetAttribLocation(sprog_part, "i_color");
	sprog_part_attribs.i_tc = glGetAttribLocation(sprog_part, "i_tc");

	sprog_part_uniforms.mat_proj = glGetUniformLocation(sprog_part, "mat_proj");
	sprog_part_uniforms.mat_view = glGetUniformLocation(sprog_part, "mat_view");
	sprog_part_uniforms.realtime = glGetUniformLocation(sprog_part, "realtime");
	sprog_part_uniforms.tex_main = glGetUniformLocation(sprog_part, "tex_main");
	sprog_part_uniforms.tex_ramptable = glGetUniformLocation(sprog_part, "tex_ramptable");

	GLSL_UseShader(sprog_part);
	glGenVertexArrays(1, &vao_part);
	glGenBuffers(1, &vbo_part);
	glBindVertexArray(vao_part);
	xtr_buffer_allocate(&base_xtr, 1, sizeof(va_part), XTR_BUFFER_TYPE_VERTEX_ATTRIBUTES, XTR_ACCESS_HINT_DRAW_DYNAMIC);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_part);
	xtr_buffer_load(&base_xtr, 1, 0, sizeof(va_part), va_part);
	glBufferData(GL_ARRAY_BUFFER, sizeof(va_part), va_part, GL_DYNAMIC_DRAW); // Make sure we fill it with a lot of nothing for now
	glVertexAttribPointer(sprog_part_attribs.i_starttime, 1, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->starttime)));
	glVertexAttribPointer(sprog_part_attribs.i_deadtime, 1, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->deadtime)));
	glVertexAttribPointer(sprog_part_attribs.i_org0, 3, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->org0)));
	glVertexAttribPointer(sprog_part_attribs.i_vel0, 3, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->vel0)));
	glVertexAttribPointer(sprog_part_attribs.i_grav, 1, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->grav)));
	glVertexAttribPointer(sprog_part_attribs.i_explode, 3, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->explode)));
	glVertexAttribPointer(sprog_part_attribs.i_rampoffs, 1, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->rampoffs)));
	glVertexAttribPointer(sprog_part_attribs.i_rampspeed, 1, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->rampspeed)));
	glVertexAttribPointer(sprog_part_attribs.i_color, 3, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->c)));
	glVertexAttribPointer(sprog_part_attribs.i_tc, 2, GL_FLOAT, GL_FALSE, sizeof(va_part[0]), (void *)(&(((glparticlevert_t *)0)->tc)));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glEnableVertexAttribArray(sprog_part_attribs.i_starttime);
	glEnableVertexAttribArray(sprog_part_attribs.i_deadtime);
	glEnableVertexAttribArray(sprog_part_attribs.i_org0);
	glEnableVertexAttribArray(sprog_part_attribs.i_vel0);
	glEnableVertexAttribArray(sprog_part_attribs.i_grav);
	glEnableVertexAttribArray(sprog_part_attribs.i_explode);
	glEnableVertexAttribArray(sprog_part_attribs.i_rampoffs);
	glEnableVertexAttribArray(sprog_part_attribs.i_rampspeed);
	glEnableVertexAttribArray(sprog_part_attribs.i_starttime);
	glEnableVertexAttribArray(sprog_part_attribs.i_color);
	glEnableVertexAttribArray(sprog_part_attribs.i_tc);

	// Load colour ramps
	for (i = 0; i < 8; i++) {
		color = (byte *)&d_8to24table[ramp1[i]];
		for (j = 0; j < 3; j++) { ramptable[0+i][j] = ((float)color[j])/255.0f; }
		color = (byte *)&d_8to24table[ramp2[i]];
		for (j = 0; j < 3; j++) { ramptable[9+i][j] = ((float)color[j])/255.0f; }
	}
	for (j = 0; j < 3; j++) { ramptable[0+8][j] = ramptable[0+7][j]; }
	for (j = 0; j < 3; j++) { ramptable[9+8][j] = ramptable[9+7][j]; }

	for (i = 0; i < 6; i++) {
		color = (byte *)&d_8to24table[ramp3[i]];
		for (j = 0; j < 3; j++) { ramptable[18+i][j] = ((float)color[j])/255.0f; }
	}
	for (j = 0; j < 3; j++) { ramptable[18+6][j] = ramptable[18+5][j]; }

	glGenTextures(1, &tex_ramptable);
	glBindTexture(GL_TEXTURE_2D, tex_ramptable);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
	glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB32F, 8+1+8+1+6+1, 1, 0, GL_RGB, GL_FLOAT, ramptable[0]);
	xtr_texture_allocate_2d(&base_xtr, 4, XTR_TEXTURE_DATA_TYPE_RGB32F, XTR_TEXTURE_INTERPOLATION_NEAREST, 8+1+8+1+6+1, 1);
	xtr_texture_load_2d(&base_xtr, 4, 0, 0, 8+1+8+1+6+1, 1, 12, 12*(8+1+8+1+6+1)*1, ramptable[0]);
	glBindTexture(GL_TEXTURE_2D, 0);
	glUniform1i(sprog_part_uniforms.tex_main, 0);
	glUniform1i(sprog_part_uniforms.tex_ramptable, 1);

	glBindVertexArray(0);
	GLSL_DefaultShader();
}

void GLSL_EnsureShaderCompile(GLuint sobj, const char *name, const char *stage) {
	char *log = NULL;
	GLint log_len = 0;
	GLint result = GL_FALSE;

	glGetShaderiv(sobj, GL_INFO_LOG_LENGTH, &log_len);
	log = malloc(log_len+1);
	glGetShaderInfoLog(sobj, log_len+1, NULL, log);
	// Sys_Printf() can only handle a small buffer right now!
	printf("Shader log for \"%s\", %s stage:\n", name, stage);
	printf("------------------------------\n");
	printf("%s\n", log);
	printf("==============================\n");
	free(log);
	glGetShaderiv(sobj, GL_COMPILE_STATUS, &result);

	if (result == GL_FALSE) {
		Sys_Error("GLSL shader compile failed for \"%s\", %s stage", name, stage);
	}
}

void GLSL_EnsureShaderProgramLink(GLuint sprog, const char *name) {
	char *log = NULL;
	GLint log_len = 0;
	GLint result = GL_FALSE;

	glGetProgramiv(sprog, GL_INFO_LOG_LENGTH, &log_len);
	log = malloc(log_len+1);
	glGetProgramInfoLog(sprog, log_len+1, NULL, log);
	// Sys_Printf() can only handle a small buffer right now!
	printf("Shader program log for \"%s\":\n", name);
	printf("------------------------------\n");
	printf("%s\n", log);
	printf("==============================\n");
	free(log);
	glGetProgramiv(sprog, GL_LINK_STATUS, &result);

	if (result == GL_FALSE) {
		Sys_Error("GLSL shader program link failed for \"%s\"", name);
	}
}

GLuint GLSL_CreateShaderProgram(const char *name, const char *v_code, const char *f_code) {
	GLuint v_obj, f_obj;
	GLuint prog;
	const char *v_code_ptrs[2];
	const char *f_code_ptrs[2];

	v_code_ptrs[0] = (is_opengl_es ?
		"#version 300 es\n"
		"layout(std140) uniform;\n"
		"precision highp float;\n"
		"#line 1\n"
	:
		"#version 150\n"
		"#define highp\n"
		"#define mediump\n"
		"#define lowp\n"
		"#line 1\n"
	);
	f_code_ptrs[0] = (is_opengl_es ?
		"#version 300 es\n"
		"layout(std140) uniform;\n"
		"#define gl_FragColor o_color\n"
		"out mediump vec4 o_color;\n"
		"precision mediump float;\n"
		"#line 1\n"
	:
		"#version 150\n"
		"#define highp\n"
		"#define mediump\n"
		"#define lowp\n"
		"#line 1\n"
	);
	v_code_ptrs[1] = v_code;
	f_code_ptrs[1] = f_code;

	Sys_Printf("Loading shader program \"%s\"\n", name);

	v_obj = glCreateShader(GL_VERTEX_SHADER);
	f_obj = glCreateShader(GL_FRAGMENT_SHADER);
	glShaderSource(v_obj, 2, v_code_ptrs, NULL);
	glShaderSource(f_obj, 2, f_code_ptrs, NULL);
	glCompileShader(v_obj);
	GLSL_EnsureShaderCompile(v_obj, name, "vertex");
	glCompileShader(f_obj);
	GLSL_EnsureShaderCompile(f_obj, name, "fragment");

	prog = glCreateProgram();
	glAttachShader(prog, v_obj);
	glAttachShader(prog, f_obj);
	glLinkProgram(prog);
	GLSL_EnsureShaderProgramLink(prog, name);

	return prog;
}

void GLSL_DefaultShader(void) {
	glUseProgram(0);
}

void GLSL_UseShader(GLuint sprog) {
	glUseProgram(sprog);
}
