/*
Copyright (C) 1996-1997 Id Software, Inc.

This program is free software; you can redistribute it and/or
modify it under the terms of the GNU General Public License
as published by the Free Software Foundation; either version 2
of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  

See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA.

*/
// r_main.c

#include "quakedef.h"
#include "r_local.h"

extern void R_DrawBrushModel (entity_t *e);
extern void R_DrawWaterSurfaces (void);
extern void R_DrawWorld (void);
extern void R_RenderBrushPoly (msurface_t *fa);
extern void R_RenderDlights (void);
extern void R_DispatchModelDraw(void);

extern void V_CalcBlend (void);

entity_t	r_worldentity;

qboolean	r_cache_thrash;		// compatability

vec3_t		modelorg, r_entorigin;
entity_t	*currententity;

int			r_visframecount;	// bumped when going to a new PVS
int			r_framecount;		// used for dlight push checking

mplane_t	frustum[4];

int			c_brush_polys, c_alias_polys;

qboolean	envmap;				// true during envmap command capture 

int			particletexture;	// little dot for particles
int			playertextures[MAX_PLAYERTEXTURES];		// up to 16 color translated skins

//
// view origin
//
vec3_t	vup;
vec3_t	vpn;
vec3_t	vright;
vec3_t	r_origin;

float	r_world_matrix[16];
float	r_base_world_matrix[16];
float	r_proj_2d_matrix[16];
float	r_proj_3d_matrix[16];

//
// screen size info
//
refdef_t	r_refdef;

mleaf_t		*r_viewleaf, *r_oldviewleaf;

texture_t	*r_notexture_mip;

float		d_lightstylevalue_f[256];


void R_MarkLeaves (void);

cvar_t	r_norefresh = {"r_norefresh","0"};
cvar_t	r_drawentities = {"r_drawentities","1"};
cvar_t	r_drawviewmodel = {"r_drawviewmodel","1"};
cvar_t	r_speeds = {"r_speeds","0"};
cvar_t	r_fullbright = {"r_fullbright","0"};
cvar_t	r_lightmap = {"r_lightmap","0"};
cvar_t	r_novis = {"r_novis","0"};

cvar_t	gl_finish = {"gl_finish","0"};
cvar_t	gl_cull = {"gl_cull","1"};
cvar_t	gl_polyblend = {"gl_polyblend","1"};
cvar_t	gl_flashblend = {"gl_flashblend","1"};
cvar_t	gl_playermip = {"gl_playermip","0"};
cvar_t	gl_nocolors = {"gl_nocolors","0"};
cvar_t	gl_keeptjunctions = {"gl_keeptjunctions","0"};
cvar_t	gl_reporttjunctions = {"gl_reporttjunctions","0"};
cvar_t	gl_doubleeyes = {"gl_doubleeys", "1"};


/*
=============
R_DepthRange

Wrapper for OpenGL ES compatibility.
=============
*/

void R_DepthRange (float dmin, float dmax)
{
	static PFNGLDEPTHRANGEFPROC glDepthRangef_but_not_fucked = NULL;
	if (is_opengl_es) {
		// FIXME: Needs to be glDepthRangef() in GLES, but the current GLAD loader lacks it! ... except in non-GLES contexts. --GM
		if (glDepthRangef_but_not_fucked == NULL) {
			glDepthRangef_but_not_fucked = (void *)glXGetProcAddress("glDepthRangef");
		}
		glDepthRangef_but_not_fucked(gldepthmin, gldepthmax);
	} else {
		glDepthRangef(gldepthmin, gldepthmax);
	}
}


/*
=================
R_CullBox

Returns true if the box is completely outside the frustom
=================
*/
qboolean R_CullBox (vec3_t mins, vec3_t maxs)
{
	int		i;

	for (i=0 ; i<4 ; i++)
		if (BoxOnPlaneSide (mins, maxs, &frustum[i]) == 2)
			return true;
	return false;
}


void R_RotateForEntity (float *m4, entity_t *e)
{
	float s, c;
	vec3_t point;
	int i;

	//glTranslatef (e->origin[0],  e->origin[1],  e->origin[2]);
	m4[(3*4)+0] += 0.0f
		+ m4[(0*4)+0]*e->origin[0]
		+ m4[(1*4)+0]*e->origin[1]
		+ m4[(2*4)+0]*e->origin[2]
		;
	m4[(3*4)+1] += 0.0f
		+ m4[(0*4)+1]*e->origin[0]
		+ m4[(1*4)+1]*e->origin[1]
		+ m4[(2*4)+1]*e->origin[2]
		;
	m4[(3*4)+2] += 0.0f
		+ m4[(0*4)+2]*e->origin[0]
		+ m4[(1*4)+2]*e->origin[1]
		+ m4[(2*4)+2]*e->origin[2]
		;

	//glRotatef (e->angles[1],  0, 0, 1);
	s = sinf(DEG2RAD(e->angles[1]));
	c = cosf(DEG2RAD(e->angles[1]));
	for (i = 0; i < 3; i++) {
		point[0] = m4[(0*4)+i];
		point[1] = m4[(1*4)+i];
		point[2] = m4[(2*4)+i];
		m4[(0*4)+i] = (point[1]*s) + (point[0]*c);
		m4[(1*4)+i] = (point[1]*c) - (point[0]*s);
		m4[(2*4)+i] = point[2];
	}

	//glRotatef (-e->angles[0],  0, 1, 0);
	s = sinf(DEG2RAD(-e->angles[0]));
	c = cosf(DEG2RAD(-e->angles[0]));
	for (i = 0; i < 3; i++) {
		point[0] = m4[(0*4)+i];
		point[1] = m4[(1*4)+i];
		point[2] = m4[(2*4)+i];
		m4[(0*4)+i] = (point[0]*c) - (point[2]*s);
		m4[(1*4)+i] = point[1];
		m4[(2*4)+i] = (point[0]*s) + (point[2]*c);
	}

	//glRotatef (e->angles[2],  1, 0, 0);
	// TODO: CONFIRM THAT THIS WORKS CORRECTLY!
	s = sinf(DEG2RAD(e->angles[2]));
	c = cosf(DEG2RAD(e->angles[2]));
	for (i = 0; i < 3; i++) {
		point[0] = m4[(0*4)+i];
		point[1] = m4[(1*4)+i];
		point[2] = m4[(2*4)+i];
		m4[(0*4)+i] = point[0];
		m4[(1*4)+i] = (point[2]*s) + (point[1]*c);
		m4[(2*4)+i] = (point[2]*c) - (point[1]*s);
	}
}

/*
=============================================================

  SPRITE MODELS

=============================================================
*/

/*
================
R_GetSpriteFrame
================
*/
mspriteframe_t *R_GetSpriteFrame (entity_t *currententity)
{
	msprite_t		*psprite;
	mspritegroup_t	*pspritegroup;
	mspriteframe_t	*pspriteframe;
	int				i, numframes, frame;
	float			*pintervals, fullinterval, targettime, time;

	psprite = currententity->model->cache.data;
	frame = currententity->frame;

	if ((frame >= psprite->numframes) || (frame < 0))
	{
		Con_Printf ("R_DrawSprite: no such frame %d\n", frame);
		frame = 0;
	}

	if (psprite->frames[frame].type == SPR_SINGLE)
	{
		pspriteframe = psprite->frames[frame].frameptr;
	}
	else
	{
		pspritegroup = (mspritegroup_t *)psprite->frames[frame].frameptr;
		pintervals = pspritegroup->intervals;
		numframes = pspritegroup->numframes;
		fullinterval = pintervals[numframes-1];

		time = cl.time + currententity->syncbase;

	// when loading in Mod_LoadSpriteGroup, we guaranteed all interval values
	// are positive, so we don't have to worry about division by 0
		targettime = time - ((int)(time / fullinterval)) * fullinterval;

		for (i=0 ; i<(numframes-1) ; i++)
		{
			if (pintervals[i] > targettime)
				break;
		}

		pspriteframe = pspritegroup->frames[i];
	}

	return pspriteframe;
}


/*
=================
R_DrawSpriteModel

=================
*/
void R_DrawSpriteModel (entity_t *e)
{
	mspriteframe_t	*frame;
	float		*up, *right;
	vec3_t		v_forward, v_right, v_up;
	msprite_t	*psprite;
	int		i;
	const gltexture_t *gltex;

	// don't even bother culling, because it's just a single
	// polygon without a surface cache
	frame = R_GetSpriteFrame (e);
	psprite = currententity->model->cache.data;

	if (psprite->type == SPR_ORIENTED)
	{	// bullet marks on walls
		AngleVectors (currententity->angles, v_forward, v_right, v_up);
		up = v_up;
		right = v_right;
	}
	else
	{	// normal sprite
		up = vup;
		right = vright;
	}

	glEnable (GL_BLEND);

	glBindVertexArray(vao_3dtex);

	GLSL_UseShader(sprog_3dtex);

	gltex = frame->gl_texturenum;
	glBindTexture(GL_TEXTURE_2D, gltex->texnum);

	for (i = 0; i < 4; i++) {
		if (gltex == NULL) {
			va_3dtex[i][5] = 0.0f;
			va_3dtex[i][6] = 0.0f;
			va_3dtex[i][7] = 1.0f;
			va_3dtex[i][8] = 1.0f;
		} else {
			va_3dtex[i][5] = ((float)(gltex->x0))/(float)(gltex->atlas->width);
			va_3dtex[i][6] = ((float)(gltex->y0))/(float)(gltex->atlas->height);
			va_3dtex[i][7] = ((float)(gltex->width))/(float)(gltex->atlas->width);
			va_3dtex[i][8] = ((float)(gltex->height))/(float)(gltex->atlas->height);
		}
	}

	va_3dtex[0][3] = 0.0f; va_3dtex[0][4] = 1.0f;
	VectorMA (e->origin, frame->down, up, &va_3dtex[0][0]);
	VectorMA (&va_3dtex[0][0], frame->left, right, &va_3dtex[0][0]);
	va_3dtex[1][3] = 0.0f; va_3dtex[1][4] = 0.0f;
	VectorMA (e->origin, frame->up, up, &va_3dtex[1][0]);
	VectorMA (&va_3dtex[1][0], frame->left, right, &va_3dtex[1][0]);
	va_3dtex[2][3] = 1.0f; va_3dtex[2][4] = 1.0f;
	VectorMA (e->origin, frame->down, up, &va_3dtex[2][0]);
	VectorMA (&va_3dtex[2][0], frame->right, right, &va_3dtex[2][0]);
	va_3dtex[3][3] = 1.0f; va_3dtex[3][4] = 0.0f;
	VectorMA (e->origin, frame->up, up, &va_3dtex[3][0]);
	VectorMA (&va_3dtex[3][0], frame->right, right, &va_3dtex[3][0]);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_3dtex);
	glBufferData(GL_ARRAY_BUFFER, sizeof(va_3dtex), &va_3dtex[0][0], GL_STREAM_DRAW);
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);

	GLSL_DefaultShader();
	glBindVertexArray(0);

	glDisable (GL_BLEND);
}

/*
=============================================================

  ALIAS MODELS

=============================================================
*/


#define NUMVERTEXNORMALS	162

float	r_avertexnormals[NUMVERTEXNORMALS][3] = {
#include "anorms.h"
};

vec3_t	shadevector;
float	shadelight, ambientlight;

// precalculated dot products for quantized angles
#define SHADEDOT_QUANT 16
float	r_avertexnormal_dots[SHADEDOT_QUANT][256] =
#include "anorm_dots.h"
;

float	*shadedots = r_avertexnormal_dots[0];

int	lastposenum;

struct sprog_aliasmodel_va_s *aliasbuf = NULL;
int aliasbuf_len = 0;

/*
=============
GL_DrawAliasFrame
=============
*/
void GL_DrawAliasFrame (aliashdr_t *paliashdr, int posenum, const gltexture_t *gltex)
{
	float	s, t;
	float 	l;
	int		i, j;
	int		index;
	trivertx_t	*v, *verts;
	int		list;
	int		*order;
	vec3_t	point;
	float	*normal;
	int		count;
	GLenum draw_mode;

lastposenum = posenum;

	verts = (trivertx_t *)((byte *)paliashdr + paliashdr->posedata);
	verts += posenum * paliashdr->poseverts;
	order = (int *)((byte *)paliashdr + paliashdr->commands);

	GLSL_UseShader(sprog_aliasmodel);
	glBindVertexArray(vao_aliasmodel);

	while (1)
	{
		// get the vertex count and primitive type
		count = *order++;
		if (!count)
			break;		// done
		if (count < 0)
		{
			count = -count;
			draw_mode = GL_TRIANGLE_FAN;
		}
		else
			draw_mode = GL_TRIANGLE_STRIP;

		if (count > aliasbuf_len) {
			aliasbuf_len = count + 32;
			Sys_Printf("resizing alias buffers -> %d/%d\n", count, aliasbuf_len);
			aliasbuf = realloc(aliasbuf, sizeof(aliasbuf[0])*aliasbuf_len);
			glBindBuffer(GL_ARRAY_BUFFER, vbo_aliasmodel);
			glBufferData(GL_ARRAY_BUFFER, sizeof(aliasbuf[0])*aliasbuf_len, NULL, GL_STREAM_DRAW);
			glBindBuffer(GL_ARRAY_BUFFER, 0);
		}
		// normals and vertexes come from the frame list
		// texture coordinates come from the draw list
		for (i = 0; i < count; i++) {
			aliasbuf[i].v[0] = verts[i].v[0];
			aliasbuf[i].v[1] = verts[i].v[1];
			aliasbuf[i].v[2] = verts[i].v[2];
			aliasbuf[i].c = shadedots[verts[i].lightnormalindex] * shadelight;
			aliasbuf[i].tc[0] = *(float *)&order[(i*2)+0];
			aliasbuf[i].tc[1] = *(float *)&order[(i*2)+1];
			if (gltex == NULL) {
				aliasbuf[i].tc_main_bounds[0] = 0.0f;
				aliasbuf[i].tc_main_bounds[1] = 0.0f;
				aliasbuf[i].tc_main_bounds[2] = 1.0f;
				aliasbuf[i].tc_main_bounds[3] = 1.0f;
			} else {
				aliasbuf[i].tc_main_bounds[0] = ((float)(gltex->x0))/(float)(gltex->atlas->width);
				aliasbuf[i].tc_main_bounds[1] = ((float)(gltex->y0))/(float)(gltex->atlas->height);
				aliasbuf[i].tc_main_bounds[2] = ((float)(gltex->width))/(float)(gltex->atlas->width);
				aliasbuf[i].tc_main_bounds[3] = ((float)(gltex->height))/(float)(gltex->atlas->height);
			}
		}
		glBindBuffer(GL_ARRAY_BUFFER, vbo_aliasmodel);
		glBufferSubData(GL_ARRAY_BUFFER, 0, sizeof(aliasbuf[0])*count, aliasbuf);
		glBindBuffer(GL_ARRAY_BUFFER, 0);

		glDrawArrays(draw_mode, 0, count);
		order += 2*count;
		verts += count;
	}

	glBindVertexArray(0);
	GLSL_DefaultShader();
}


/*
=================
R_SetupAliasFrame

=================
*/
void R_SetupAliasFrame (int frame, aliashdr_t *paliashdr, const gltexture_t *gltex)
{
	int				pose, numposes;
	float			interval;

	if ((frame >= paliashdr->numframes) || (frame < 0))
	{
		Con_DPrintf ("R_AliasSetupFrame: no such frame %d\n", frame);
		frame = 0;
	}

	pose = paliashdr->frames[frame].firstpose;
	numposes = paliashdr->frames[frame].numposes;

	if (numposes > 1)
	{
		interval = paliashdr->frames[frame].interval;
		pose += (int)(cl.time / interval) % numposes;
	}

	GL_DrawAliasFrame (paliashdr, pose, gltex);
}



/*
=================
R_DrawAliasModel

=================
*/
void R_DrawAliasModel (entity_t *e)
{
	int			i, j;
	int			lnum;
	vec3_t		dist;
	float		add;
	float		is_doubled_eyes;
	model_t		*clmodel;
	vec3_t		mins, maxs;
	aliashdr_t	*paliashdr;
	trivertx_t	*verts, *v;
	int			index;
	float		s, t, an;
	int			anim;
	float	mat_model[16];

	clmodel = currententity->model;

	VectorAdd (currententity->origin, clmodel->mins, mins);
	VectorAdd (currententity->origin, clmodel->maxs, maxs);

	if (R_CullBox (mins, maxs))
		return;


	VectorCopy (currententity->origin, r_entorigin);
	VectorSubtract (r_origin, r_entorigin, modelorg);

	//
	// get lighting information
	//

	ambientlight = shadelight = R_LightPoint (currententity->origin);

	// allways give the gun some light
	if (e == &cl.viewent && ambientlight < 24)
		ambientlight = shadelight = 24;

	for (lnum=0 ; lnum<MAX_DLIGHTS ; lnum++)
	{
		if (cl_dlights[lnum].die >= cl.time)
		{
			VectorSubtract (currententity->origin,
							cl_dlights[lnum].origin,
							dist);
			add = cl_dlights[lnum].radius - Length(dist);

			if (add > 0) {
				ambientlight += add;
				//ZOID models should be affected by dlights as well
				shadelight += add;
			}
		}
	}

	// clamp lighting so it doesn't overbright as much
	if (ambientlight > 128)
		ambientlight = 128;
	if (ambientlight + shadelight > 192)
		shadelight = 192 - ambientlight;

	// ZOID: never allow players to go totally black
	i = currententity - cl_entities;
	if (i >= 1 && i<=cl.maxclients /* && !strcmp (currententity->model->name, "progs/player.mdl") */)
		if (ambientlight < 8)
			ambientlight = shadelight = 8;

	// HACK HACK HACK -- no fullbright colors, so make torches full light
	if (!strcmp (clmodel->name, "progs/flame2.mdl")
		|| !strcmp (clmodel->name, "progs/flame.mdl") )
		ambientlight = shadelight = 256;

	shadedots = r_avertexnormal_dots[((int)(e->angles[1] * (SHADEDOT_QUANT / 360.0))) & (SHADEDOT_QUANT - 1)];
	shadelight = shadelight / 200.0;
	
	an = e->angles[1]/180*M_PI;
	shadevector[0] = cos(-an);
	shadevector[1] = sin(-an);
	shadevector[2] = 1;
	VectorNormalize (shadevector);

	//
	// locate the proper data
	//
	paliashdr = (aliashdr_t *)Mod_Extradata (currententity->model);

	c_alias_polys += paliashdr->numtris;

	//
	// draw all the triangles
	//

	for (i = 0; i < 4; i++) {
		for (j = 0; j < 4; j++) {
			mat_model[(j*4)+i] = (i == j ? 1.0f : 0.0f);
		}
	}
	R_RotateForEntity (mat_model, e);

	is_doubled_eyes = (!strcmp (clmodel->name, "progs/eyes.mdl") && gl_doubleeyes.value) ? 1.0f : 0.0f;
	// eyes case: glTranslatef (paliashdr->scale_origin[0], paliashdr->scale_origin[1], paliashdr->scale_origin[2] - (22 + 8));
	//glTranslatef (paliashdr->scale_origin[0], paliashdr->scale_origin[1], paliashdr->scale_origin[2]);
	for (i = 0; i < 3; i++) {
		mat_model[(3*4)+i] += 0.0f
			+ mat_model[(0*4)+i]*paliashdr->scale_origin[0]
			+ mat_model[(1*4)+i]*paliashdr->scale_origin[1]
			+ mat_model[(2*4)+i]*(paliashdr->scale_origin[2]-(is_doubled_eyes*(22+8)))
			;
	}
	// eyes case: glScalef (paliashdr->scale[0]*2, paliashdr->scale[1]*2, paliashdr->scale[2]*2);
	//glScalef (paliashdr->scale[0], paliashdr->scale[1], paliashdr->scale[2]);
	for (i = 0; i < 3; i++) {
		for (j = 0; j < 3; j++) {
			mat_model[(j*4)+i] *= paliashdr->scale[j];
		}
	}

	anim = (int)(cl.time*10) & 3;
	GLSL_UseShader(sprog_aliasmodel);
	glUniformMatrix4fv(sprog_aliasmodel_uniforms.mat_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_aliasmodel_uniforms.mat_view, 1, GL_FALSE, r_world_matrix);
	glUniformMatrix4fv(sprog_aliasmodel_uniforms.mat_model, 1, GL_FALSE, mat_model);
	glBindTexture(GL_TEXTURE_2D, paliashdr->gl_texturenum[currententity->skinnum][anim]->texnum);

	// we can't dynamically colormap textures, so they are cached
	// seperately for the players.  Heads are just uncolored.
	if (currententity->colormap != vid.colormap && !gl_nocolors.value)
	{
		i = currententity - cl_entities;
		if (i >= 1 && i<=cl.maxclients /* && !strcmp (currententity->model->name, "progs/player.mdl") */)
			glBindTexture(GL_TEXTURE_2D, playertextures[i-1]);
	}
	GLSL_DefaultShader();

	R_SetupAliasFrame (currententity->frame, paliashdr, paliashdr->gl_texturenum[currententity->skinnum][anim]);
}

//==================================================================================

/*
=============
R_DrawEntitiesOnList
=============
*/
void R_DrawEntitiesOnList (void)
{
	int		i;

	if (!r_drawentities.value)
		return;

	// draw sprites seperately, because of alpha blending
	for (i=0 ; i<cl_numvisedicts ; i++)
	{
		currententity = cl_visedicts[i];

		switch (currententity->model->type)
		{
		case mod_alias:
			R_DrawAliasModel (currententity);
			break;

		case mod_brush:
			R_DrawBrushModel (currententity);
			break;

		default:
			break;
		}
	}

	for (i=0 ; i<cl_numvisedicts ; i++)
	{
		currententity = cl_visedicts[i];

		switch (currententity->model->type)
		{
		case mod_sprite:
			R_DrawSpriteModel (currententity);
			break;
		}
	}
}

/*
=============
R_DrawViewModel
=============
*/
void R_DrawViewModel (void)
{
	float		ambient[4], diffuse[4];
	int			j;
	int			lnum;
	vec3_t		dist;
	float		add;
	dlight_t	*dl;
	int			ambientlight, shadelight;

	if (!r_drawviewmodel.value)
		return;

	if (chase_active.value)
		return;

	if (envmap)
		return;

	if (!r_drawentities.value)
		return;

	if (cl.items & IT_INVISIBILITY)
		return;

	if (cl.stats[STAT_HEALTH] <= 0)
		return;

	currententity = &cl.viewent;
	if (!currententity->model)
		return;

	j = R_LightPoint (currententity->origin);

	if (j < 24)
		j = 24;		// allways give some light on gun
	ambientlight = j;
	shadelight = j;

// add dynamic lights		
	for (lnum=0 ; lnum<MAX_DLIGHTS ; lnum++)
	{
		dl = &cl_dlights[lnum];
		if (!dl->radius)
			continue;
		if (!dl->radius)
			continue;
		if (dl->die < cl.time)
			continue;

		VectorSubtract (currententity->origin, dl->origin, dist);
		add = dl->radius - Length(dist);
		if (add > 0)
			ambientlight += add;
	}

	ambient[0] = ambient[1] = ambient[2] = ambient[3] = (float)ambientlight / 128;
	diffuse[0] = diffuse[1] = diffuse[2] = diffuse[3] = (float)shadelight / 128;

	// hack the depth range to prevent view model from poking into walls
	R_DepthRange(gldepthmin, gldepthmin + 0.3*(gldepthmax-gldepthmin));
	R_DrawAliasModel (currententity);
	R_DepthRange(gldepthmin, gldepthmax);
}


/*
============
R_PolyBlend
============
*/
void R_PolyBlend (void)
{
	int w, h;

	if (!gl_polyblend.value)
		return;
	if (!v_blend[3])
		return;

	glEnable (GL_BLEND);
	glDisable (GL_DEPTH_TEST);

	glBindVertexArray(vao_2dflat);

	GLSL_UseShader(sprog_2dflat);

	glUniformMatrix4fv(sprog_2dflat_uniforms.mat_proj, 1, GL_FALSE, r_proj_2d_matrix);
	glUniform4fv(sprog_2dflat_uniforms.color, 1, v_blend);

	w = vid.width;
	h = vid.height;
	va_2dflat[0][0] = 0; va_2dflat[0][1] = 0;
	va_2dflat[1][0] = 0+w; va_2dflat[1][1] = 0;
	va_2dflat[2][0] = 0; va_2dflat[2][1] = 0+h;
	va_2dflat[3][0] = 0+w; va_2dflat[3][1] = 0+h;
	glBindBuffer(GL_ARRAY_BUFFER, vbo_2dflat);
	glBufferData(GL_ARRAY_BUFFER, sizeof(va_2dflat), &va_2dflat[0][0], GL_STREAM_DRAW);
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);

	GLSL_DefaultShader();
	glBindVertexArray(0);

	glEnable (GL_DEPTH_TEST);
	glDisable (GL_BLEND);
}


int SignbitsForPlane (mplane_t *out)
{
	int	bits, j;

	// for fast box on planeside test

	bits = 0;
	for (j=0 ; j<3 ; j++)
	{
		if (out->normal[j] < 0)
			bits |= 1<<j;
	}
	return bits;
}


void R_SetFrustum (void)
{
	int		i;

	if (r_refdef.fov_x == 90) 
	{
		// front side is visible

		VectorAdd (vpn, vright, frustum[0].normal);
		VectorSubtract (vpn, vright, frustum[1].normal);

		VectorAdd (vpn, vup, frustum[2].normal);
		VectorSubtract (vpn, vup, frustum[3].normal);
	}
	else
	{
		// rotate VPN right by FOV_X/2 degrees
		RotatePointAroundVector( frustum[0].normal, vup, vpn, -(90-r_refdef.fov_x / 2 ) );
		// rotate VPN left by FOV_X/2 degrees
		RotatePointAroundVector( frustum[1].normal, vup, vpn, 90-r_refdef.fov_x / 2 );
		// rotate VPN up by FOV_X/2 degrees
		RotatePointAroundVector( frustum[2].normal, vright, vpn, 90-r_refdef.fov_y / 2 );
		// rotate VPN down by FOV_X/2 degrees
		RotatePointAroundVector( frustum[3].normal, vright, vpn, -( 90 - r_refdef.fov_y / 2 ) );
	}

	for (i=0 ; i<4 ; i++)
	{
		frustum[i].type = PLANE_ANYZ;
		frustum[i].dist = DotProduct (r_origin, frustum[i].normal);
		frustum[i].signbits = SignbitsForPlane (&frustum[i]);
	}
}



/*
===============
R_SetupFrame
===============
*/
void R_SetupFrame (void)
{
	int				edgecount;
	vrect_t			vrect;
	float			w, h;

// don't allow cheats in multiplayer
	if (cl.maxclients > 1)
		Cvar_Set ("r_fullbright", "0");

	R_AnimateLight ();

	r_framecount++;

// build the transformation matrix for the given view angles
	VectorCopy (r_refdef.vieworg, r_origin);

	AngleVectors (r_refdef.viewangles, vpn, vright, vup);

// current viewleaf
	r_oldviewleaf = r_viewleaf;
	r_viewleaf = Mod_PointInLeaf (r_origin, cl.worldmodel);

	V_SetContentsColor (r_viewleaf->contents);
	V_CalcBlend ();

	r_cache_thrash = false;

	c_brush_polys = 0;
	c_alias_polys = 0;

}


void MYgluPerspective( GLdouble fovy, GLdouble aspect,
		     GLdouble zNear, GLdouble zFar )
{
   GLdouble xmin, xmax, ymin, ymax;

   ymax = zNear * tan( fovy * M_PI / 360.0 );
   ymin = -ymax;

   xmin = ymin * aspect;
   xmax = ymax * aspect;

   // Handle as per glFrustum() defined in the OpenGL 1.0 specification
   //glFrustum( xmin, xmax, ymin, ymax, zNear, zFar );
   r_proj_3d_matrix[(0*4)+0] = (2.0f*zNear)/(xmax-xmin);
   r_proj_3d_matrix[(1*4)+0] = 0.0f;
   r_proj_3d_matrix[(2*4)+0] = (xmax+xmin)/(xmax-xmin);
   r_proj_3d_matrix[(3*4)+0] = 0.0f;

   r_proj_3d_matrix[(0*4)+1] = 0.0f;
   r_proj_3d_matrix[(1*4)+1] = (2.0f*zNear)/(ymax-ymin);
   r_proj_3d_matrix[(2*4)+1] = (ymax+ymin)/(ymax-ymin);
   r_proj_3d_matrix[(3*4)+1] = 0.0f;

   r_proj_3d_matrix[(0*4)+2] = 0.0f;
   r_proj_3d_matrix[(1*4)+2] = 0.0f;
   r_proj_3d_matrix[(2*4)+2] = -((zFar+zNear)/(zFar-zNear));
   r_proj_3d_matrix[(3*4)+2] = -((2.0f*zFar*zNear)/(zFar-zNear));

   r_proj_3d_matrix[(0*4)+3] = 0.0f;
   r_proj_3d_matrix[(1*4)+3] = 0.0f;
   r_proj_3d_matrix[(2*4)+3] = -1.0f;
   r_proj_3d_matrix[(3*4)+3] = 0.0f;
}


/*
=============
R_SetupGL
=============
*/
void R_SetupGL (void)
{
	float	screenaspect;
	float	yfov;
	int		i;
	extern	int glwidth, glheight;
	int		x, x2, y2, y, w, h;
	const float identity4[16] = {
		1.0f, 0.0f, 0.0f, 0.0f,
		0.0f, 1.0f, 0.0f, 0.0f,
		0.0f, 0.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f,
	};

	//
	// set up viewpoint
	//
	x = r_refdef.vrect.x * glwidth/vid.width;
	x2 = (r_refdef.vrect.x + r_refdef.vrect.width) * glwidth/vid.width;
	y = (vid.height-r_refdef.vrect.y) * glheight/vid.height;
	y2 = (vid.height - (r_refdef.vrect.y + r_refdef.vrect.height)) * glheight/vid.height;

	// fudge around because of frac screen scale
	if (x > 0)
		x--;
	if (x2 < glwidth)
		x2++;
	if (y2 < 0)
		y2--;
	if (y < glheight)
		y++;

	w = x2 - x;
	h = y - y2;

	if (envmap)
	{
		x = y2 = 0;
		w = h = 256;
	}

	glViewport (glx + x, gly + y2, w, h);
    screenaspect = (float)r_refdef.vrect.width/r_refdef.vrect.height;
//	yfov = 2*atan((float)r_refdef.vrect.height/r_refdef.vrect.width)*180/M_PI;
    MYgluPerspective (r_refdef.fov_y,  screenaspect,  4,  4096);

	glCullFace(GL_FRONT);

	// notes: in Quake coordinate space, when all angles are 0:
	// * vright points to -Y ( 0,-1, 0)
	// * vup    points to +Z ( 0, 0, 1)
	// * vpn    points to +X ( 1, 0, 0)
	// which means forward is -X.
	// When rotated 90 degrees left:
	// * vright points to +X ( 1, 0, 0)
	// * vup    points to +Z ( 0, 0, 1)
	// * vpn    points to +Y ( 0, 1, 0)
	// which means forward is -Y.
	//Sys_Printf("ang %8.3f %8.3f %8.3f\n", r_refdef.viewangles[0], r_refdef.viewangles[1], r_refdef.viewangles[2]);
	//Sys_Printf("   vR %8.3f %8.3f %8.3f\n", vright[0], vright[1], vright[2]);
	//Sys_Printf("   vU %8.3f %8.3f %8.3f\n", vup[0], vup[1], vup[2]);
	//Sys_Printf("   vF %8.3f %8.3f %8.3f\n", vpn[0], vpn[1], vpn[2]);

	// anyway, let's directly load this...

	r_world_matrix[(0*4)+0] = vright[0];
	r_world_matrix[(1*4)+0] = vright[1];
	r_world_matrix[(2*4)+0] = vright[2];
	r_world_matrix[(3*4)+0] =-DotProduct(vright, r_refdef.vieworg);

	r_world_matrix[(0*4)+1] = vup[0];
	r_world_matrix[(1*4)+1] = vup[1];
	r_world_matrix[(2*4)+1] = vup[2];
	r_world_matrix[(3*4)+1] =-DotProduct(vup, r_refdef.vieworg);

	r_world_matrix[(0*4)+2] =-vpn[0];
	r_world_matrix[(1*4)+2] =-vpn[1];
	r_world_matrix[(2*4)+2] =-vpn[2];
	r_world_matrix[(3*4)+2] = DotProduct(vpn, r_refdef.vieworg);

	r_world_matrix[(0*4)+3] = 0.0f;
	r_world_matrix[(1*4)+3] = 0.0f;
	r_world_matrix[(2*4)+3] = 0.0f;
	r_world_matrix[(3*4)+3] = 1.0f;

	//
	// set drawing parms
	//
	if (gl_cull.value)
		glEnable(GL_CULL_FACE);
	else
		glDisable(GL_CULL_FACE);

	glDisable(GL_BLEND);
	glEnable(GL_DEPTH_TEST);

	GLSL_UseShader(sprog_3dtex);
	glUniformMatrix4fv(sprog_3dtex_uniforms.mat_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_3dtex_uniforms.mat_view, 1, GL_FALSE, r_world_matrix);
	GLSL_DefaultShader();

	GLSL_UseShader(sprog_dlight);
	glUniformMatrix4fv(sprog_dlight_uniforms.mat_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_dlight_uniforms.mat_view, 1, GL_FALSE, r_world_matrix);
	glUniform1f(sprog_dlight_uniforms.realtime, realtime);
	// std140 demands vec4 alignment for arrays
	for (i = 0; i < sizeof(sprog_dlight_ubo_common.light_style_table)/sizeof(sprog_dlight_ubo_common.light_style_table[0]); i++) {
		sprog_dlight_ubo_common.light_style_table[i][0] = d_lightstylevalue_f[i];
	}
	glBindBuffer(GL_UNIFORM_BUFFER, ubo_dlight_common);
	glBufferSubData(GL_UNIFORM_BUFFER, 0, sizeof(sprog_dlight_ubo_common), &sprog_dlight_ubo_common);
	glBindBuffer(GL_UNIFORM_BUFFER, 0);
	xtr_buffer_load(&base_xtr, 5, 0, sizeof(sprog_dlight_ubo_common), &sprog_dlight_ubo_common);
	GLSL_DefaultShader();

	GLSL_UseShader(sprog_water);
	glUniformMatrix4fv(sprog_water_uniforms.mat_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_water_uniforms.mat_view, 1, GL_FALSE, r_world_matrix);
	glUniformMatrix4fv(sprog_water_uniforms.mat_model, 1, GL_FALSE, identity4);
	glUniform1f(sprog_water_uniforms.realtime, realtime);
	GLSL_DefaultShader();
}

/*
================
R_RenderScene

r_refdef must be set before the first call
================
*/
void R_RenderScene (void)
{
	R_SetupFrame ();

	R_SetFrustum ();

	R_SetupGL ();

	R_MarkLeaves ();	// done here so we know if we're in water

	R_DrawWorld ();		// adds static entities to the list

	S_ExtraUpdate ();	// don't let sound get messed up if going slow

	R_DrawEntitiesOnList ();

	R_DispatchModelDraw ();

	R_RenderDlights ();

	R_DrawParticles ();
}


/*
=============
R_Clear
=============
*/
void R_Clear (void)
{
	glClear (GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
	gldepthmin = 0;
	gldepthmax = 1;
	glDepthFunc (GL_LEQUAL);

	R_DepthRange(gldepthmin, gldepthmax);
}

/*
================
R_RenderView

r_refdef must be set before the first call
================
*/
void R_RenderView (void)
{
	double	time1, time2;
	GLfloat colors[4] = {(GLfloat) 0.0, (GLfloat) 0.0, (GLfloat) 1, (GLfloat) 0.20};

	if (r_norefresh.value)
		return;

	if (!r_worldentity.model || !cl.worldmodel)
		Sys_Error ("R_RenderView: NULL worldmodel");

	if (r_speeds.value)
	{
		glFinish ();
		time1 = Sys_FloatTime ();
		c_brush_polys = 0;
		c_alias_polys = 0;
	}

	if (gl_finish.value)
		glFinish ();

	R_Clear ();

	// render normal view

/***** Experimental silly looking fog ******
****** Use r_fullbright if you enable ******
	glFogi(GL_FOG_MODE, GL_LINEAR);
	glFogfv(GL_FOG_COLOR, colors);
	glFogf(GL_FOG_END, 512.0);
	glEnable(GL_FOG);
********************************************/

	R_RenderScene ();
	R_DrawViewModel ();
	R_DrawWaterSurfaces ();

//  More fog right here :)
//	glDisable(GL_FOG);
//  End of all fog code...

	R_PolyBlend ();

	if (r_speeds.value)
	{
//		glFinish ();
		time2 = Sys_FloatTime ();
		Con_Printf ("%3i ms  %4i wpoly %4i epoly\n", (int)((time2-time1)*1000), c_brush_polys, c_alias_polys); 
	}
}
