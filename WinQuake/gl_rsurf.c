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
// r_surf.c: surface-related refresh code

#include "quakedef.h"
#include "r_local.h"

extern void EmitSkyPolys (msurface_t *fa);
extern void EmitWaterPolys (msurface_t *fa);

extern qboolean R_CullBox (vec3_t mins, vec3_t maxs);
extern void R_DrawSkyChain (msurface_t *s);
extern void R_RotateForEntity (float *m4, entity_t *e);

int			skytexturenum;


const int lightmap_bytes = 4;

texatlas_t lightmap_atlas;

#define MAX_LIGHTMAP_WIDTH 18
#define MAX_LIGHTMAP_HEIGHT 18

#define	BLOCK_WIDTH	1024
#define	BLOCK_HEIGHT	1024

#define	MAX_LIGHTMAPS	1
int			active_lightmaps;

// the lightmap texture data needs to be kept in
// main memory so texsubimage can update properly
byte		lightmap_buf[MAXLIGHTMAPS*MAX_LIGHTMAP_WIDTH*MAX_LIGHTMAP_HEIGHT];

// For gl_texsort 0
msurface_t  *skychain = NULL;
msurface_t  *waterchain = NULL;

/*
===============
R_BuildLightMap

Prepare our light maps to be combined in a GLSL shader program
===============
*/
void R_BuildLightMap (msurface_t *surf, byte *dest, int smax, int tmax)
{
	int			t;
	int			i, j, size;
	int			maps;

	surf->cached_dlight = (surf->dlightframe == r_framecount);

	if (smax > 18 || tmax > 18) {
		Sys_Error("lightmap size too large: %d x %d\n", smax, tmax);
	}
	size = smax*tmax;

	memset(dest, 0, size*MAXLIGHTMAPS);
	if (r_fullbright.value || !cl.worldmodel->lightdata) {
		// set to full bright if no light data
		for (i=0 ; i<size ; i++) {
			dest[(i*MAXLIGHTMAPS)+0] = 255;
		}
	} else {
		for (i=0 ; i<size ; i++) {
			for (maps = 0 ; maps < MAXLIGHTMAPS && surf->styles[maps] != 255; maps++) {
				// bound, invert, and shift
				t = surf->samples[(size*maps)+i];
				t <<= 1;
				if (t > 255) {
					t = 255;
				}
				dest[i*MAXLIGHTMAPS + maps] = t;
			}
		}
	}
}


/*
===============
R_TextureAnimation

Returns the proper texture for a given time and base texture

FIXME: Needs to be recreated in a shader and use lookup tables in a uniform block. --GM
===============
*/
texture_t *R_TextureAnimation (texture_t *base)
{
	int		reletive;
	int		count;

	if (currententity->frame)
	{
		if (base->alternate_anims)
			base = base->alternate_anims;
	}
	
	if (!base->anim_total)
		return base;

	reletive = (int)(cl.time*10) % base->anim_total;

	count = 0;	
	while (base->anim_min > reletive || base->anim_max <= reletive)
	{
		base = base->anim_next;
		if (!base)
			Sys_Error ("R_TextureAnimation: broken cycle");
		if (++count > 100)
			Sys_Error ("R_TextureAnimation: infinite cycle");
	}

	return base;
}


/*
=============================================================

	BRUSH MODELS

=============================================================
*/


extern	int		solidskytexture;
extern	int		alphaskytexture;

qboolean mtexenabled = false;

/*
================
R_DrawSequentialPoly

Systems that have fast state and texture changes can
just do everything as it passes with no need to sort
================
*/
void R_DrawSequentialPoly (msurface_t *s)
{
	glpoly_t	*p;
	float		*v;
	int			i;
	texture_t	*t;
	float		ss, ss2, length;
	float		s1, t1;

	//
	// normal lightmaped poly
	//

	if (! (s->flags & (SURF_DRAWSKY|SURF_DRAWTURB) ) )
	{
		p = s->polys;

		t = R_TextureAnimation (s->texinfo->texture);

		glBindVertexArray(vao_dlight);

		// Binds lightmap to texenv 1
		glActiveTexture(GL_TEXTURE0 + 1);
		glBindTexture(GL_TEXTURE_2D, lightmap_atlas.gltex);
		// Binds world to texture env 0
		glActiveTexture(GL_TEXTURE0 + 0);
		//glBindTexture(GL_TEXTURE_2D, t->gl_texturenum->texnum);
		glBindTexture(GL_TEXTURE_2D, main_atlas.gltex);

		GLSL_UseShader(sprog_dlight);

		// ...do we really want to handle distortion here, or would that be better for a separate triangle chain?
		//glUniform1f(sprog_dlight_uniforms.distortion_strength, s->flags & SURF_UNDERWATER ? 8.0f : 0.0f);

		glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, vbo_dlight_indices);
		glDrawElements(GL_TRIANGLES, p->numtriverts, GL_UNSIGNED_SHORT, &(((unsigned short *)0)[p->firsttrivert]));
		glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);

		GLSL_DefaultShader();

		glBindVertexArray(0);

		return;
	}

	//
	// subdivided water surface warp
	//

	if (s->flags & SURF_DRAWTURB)
	{
		//glBindTexture(GL_TEXTURE_2D, s->texinfo->texture->gl_texturenum->texnum);
		//Sys_Error("This shouldn't reach here, probably? (water)");
		//EmitWaterPolys (s);
		//glBindTexture(GL_TEXTURE_2D, 0);
		return;
	}

	//
	// subdivided sky warp
	//
	if (s->flags & SURF_DRAWSKY)
	{
		//glActiveTexture(GL_TEXTURE0 + 1);
		//glBindTexture(GL_TEXTURE_2D, alphaskytexture);
		//glActiveTexture(GL_TEXTURE0 + 0);
		//glBindTexture(GL_TEXTURE_2D, solidskytexture);

		//Sys_Error("This shouldn't reach here, probably? (sky)");
		//EmitSkyPolys (s);

		//glActiveTexture(GL_TEXTURE0 + 1);
		//glBindTexture(GL_TEXTURE_2D, 0);
		//glActiveTexture(GL_TEXTURE0 + 0);
		//glBindTexture(GL_TEXTURE_2D, 0);
		return;
	}
}


/*
================
R_DrawWaterSurfaces
================
*/
void R_DrawWaterSurfaces (void)
{
	int			i;
	msurface_t	*s0, *sf, *sn; // first, follow, next
	texture_t	*t;

	//
	// go back to the world matrix
	//

	if (!waterchain)
		return;

	s0 = waterchain;
	while (s0 != NULL) {
		for (sf = s0; sf->texturechain != NULL; sf = sf->texturechain) {
			if (sf->texturechain->texinfo->texture->gl_texturenum != s0->texinfo->texture->gl_texturenum) {
				break;
			}
		}
		sn = sf->texturechain;
		sf->texturechain = NULL;
		glBindTexture(GL_TEXTURE_2D, s0->texinfo->texture->gl_texturenum->texnum);
		EmitWaterPolys (s0);
		sf->texturechain = sn;
		s0 = sn;
	}
	
	waterchain = NULL;
}


/*
================
DrawTextureChains
================
*/
void DrawTextureChains (void)
{
	if (skychain) {
		R_DrawSkyChain(skychain);
		skychain = NULL;
	}
}

void R_DispatchModelDraw(void)
{
	int	i;

	if (sprog_dlight_ubo_model_count == 0) {
		return;
	}

	// Upload model array UBO
	sprog_dlight_ubo_model_list[sprog_dlight_ubo_model_count].geom_len = 0;
	xtr_buffer_load(&base_xtr, 4, 0, sizeof(sprog_dlight_ubo_model_list[0])*(sprog_dlight_ubo_model_count+1), sprog_dlight_ubo_model_list);
	glBindBuffer(GL_UNIFORM_BUFFER, ubo_dlight_model);
	glBufferSubData(GL_UNIFORM_BUFFER, 0, sizeof(sprog_dlight_ubo_model_list[0])*(sprog_dlight_ubo_model_count+1), sprog_dlight_ubo_model_list);
	glBindBuffer(GL_UNIFORM_BUFFER, 0);

	// Set global matrices
	GLSL_UseShader(sprog_dlight);
	glUniformMatrix4fv(sprog_dlight_uniforms.mat_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_dlight_uniforms.mat_view, 1, GL_FALSE, r_world_matrix);
	GLSL_DefaultShader();

	glBindVertexArray(vao_dlight);

	// Binds lightmap to texenv 1
	glActiveTexture(GL_TEXTURE0 + 1);
	glBindTexture(GL_TEXTURE_2D, lightmap_atlas.gltex);
	// Binds world to texture env 0
	glActiveTexture(GL_TEXTURE0 + 0);
	//glBindTexture(GL_TEXTURE_2D, t->gl_texturenum->texnum);
	glBindTexture(GL_TEXTURE_2D, main_atlas.gltex);

	GLSL_UseShader(sprog_dlight);

	// FIXME: Underwater distortion is broken! --GM
	// ...do we really want to handle distortion here, or would that be better for a separate triangle chain?
	// ...or should we Do The Right Thing(tm) and put it in a fragment shader, possibly post-processing?
	// I do need to stress-test post-processing ideas at some point.
	//glUniform1f(sprog_dlight_uniforms.distortion_strength, s->flags & SURF_UNDERWATER ? 8.0f : 0.0f);

	glBindBufferBase(GL_UNIFORM_BUFFER, sprog_dlight_uniform_bindings.u_common, ubo_dlight_common);
	glBindBufferBase(GL_UNIFORM_BUFFER, sprog_dlight_uniform_bindings.u_model, ubo_dlight_model);
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, vbo_dlight_indices);
	for (i = 0; i < sprog_dlight_ubo_model_count; i++) {
		struct sprog_dlight_ubo_model_s *mu = &sprog_dlight_ubo_model_list[i];

		// Dealing with alignment while rebinding the UBO is a pain, so let's do it this way instead!
		glUniform1ui(sprog_dlight_uniforms.model_idx, (unsigned int)i);
		glDrawElements(GL_TRIANGLES, mu->geom_len, GL_UNSIGNED_SHORT, &(((char *)0)[mu->geom_offs]));
	}
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
	glBindBufferBase(GL_UNIFORM_BUFFER, sprog_dlight_uniform_bindings.u_model, 0);
	glBindBufferBase(GL_UNIFORM_BUFFER, sprog_dlight_uniform_bindings.u_common, 0);

	GLSL_DefaultShader();

	// Unbind textures
	glActiveTexture(GL_TEXTURE0 + 1);
	glBindTexture(GL_TEXTURE_2D, 0);
	glActiveTexture(GL_TEXTURE0 + 0);
	glBindTexture(GL_TEXTURE_2D, 0);

	glBindVertexArray(0);

	// And that's all we need to draw!
	sprog_dlight_ubo_model_count = 0;
}

static void DrawBrushModel_Inner (const float *mat_model, model_t *clmodel)
{
	if (clmodel->gl_numtriverts == 0) { return; }

	if (sprog_dlight_ubo_model_count > MAX_UBO_MODELS) {
		Sys_Error("attempted to send too many UBO models");
	}
	struct sprog_dlight_ubo_model_s *mu = &sprog_dlight_ubo_model_list[sprog_dlight_ubo_model_count];
	sprog_dlight_ubo_model_count++;
	mu->geom_offs = clmodel->gl_firsttrivert*sizeof(unsigned short);
	mu->geom_len = clmodel->gl_numtriverts;
	Q_memcpy(mu->mat_model, mat_model, sizeof(mu->mat_model));
}

/*
=================
R_DrawBrushModel
=================
*/
void R_DrawBrushModel (entity_t *e)
{
	int			j, k;
	vec3_t		mins, maxs;
	int			i, numsurfaces;
	msurface_t	*psurf;
	float		dot;
	mplane_t	*pplane;
	model_t		*clmodel;
	qboolean	rotated;
	float	mat_model[16];

	currententity = e;

	clmodel = e->model;

	if (e->angles[0] || e->angles[1] || e->angles[2])
	{
		rotated = true;
		for (i=0 ; i<3 ; i++)
		{
			mins[i] = e->origin[i] - clmodel->radius;
			maxs[i] = e->origin[i] + clmodel->radius;
		}
	}
	else
	{
		rotated = false;
		VectorAdd (e->origin, clmodel->mins, mins);
		VectorAdd (e->origin, clmodel->maxs, maxs);
	}

	if (R_CullBox (mins, maxs))
		return;

	VectorSubtract (r_refdef.vieworg, e->origin, modelorg);
	if (rotated)
	{
		vec3_t	temp;
		vec3_t	forward, right, up;

		VectorCopy (modelorg, temp);
		AngleVectors (e->angles, forward, right, up);
		modelorg[0] = DotProduct (temp, forward);
		modelorg[1] = -DotProduct (temp, right);
		modelorg[2] = DotProduct (temp, up);
	}

	psurf = &clmodel->surfaces[clmodel->firstmodelsurface];

// calculate dynamic lighting for bmodel if it's not an
// instanced model
	if (clmodel->firstmodelsurface != 0 && !gl_flashblend.value)
	{
		for (k=0 ; k<MAX_DLIGHTS ; k++)
		{
			if ((cl_dlights[k].die < cl.time) ||
				(!cl_dlights[k].radius))
				continue;

			R_MarkLights (&cl_dlights[k], 1<<k,
				clmodel->nodes + clmodel->hulls[0].firstclipnode);
		}
	}

	for (i = 0; i < 4; i++) {
		for (j = 0; j < 4; j++) {
			mat_model[(j*4)+i] = (i == j ? 1.0f : 0.0f);
		}
	}
e->angles[0] = -e->angles[0];	// stupid quake bug
	R_RotateForEntity (mat_model, e);
e->angles[0] = -e->angles[0];	// stupid quake bug
	//glGetFloatv(GL_MODELVIEW_MATRIX, r_world_matrix);

	DrawBrushModel_Inner(mat_model, clmodel);
}

/*
=============================================================

	WORLD MODEL

=============================================================
*/

/*
================
R_RecursiveWorldNode
================
*/
void R_RecursiveWorldNode (mnode_t *node)
{
	int			c, side;
	vec3_t		acceptpt, rejectpt;
	msurface_t	*surf;
	mleaf_t		*pleaf;
	double		dot;

// if a leaf node, draw stuff
	if (node->contents < 0)
	{
		pleaf = (mleaf_t *)node;
	// deal with model fragments in this leaf
		// TODO: Understand how this actually works, I might be able to rip it out! --GM
		if (pleaf->efrags)
			R_StoreEfrags (&pleaf->efrags);

		return;
	}

// recurse through the children
	R_RecursiveWorldNode (node->children[0]);
	R_RecursiveWorldNode (node->children[1]);

// draw stuff
	c = node->numsurfaces;

	if (c)
	{
		surf = cl.worldmodel->surfaces + node->firstsurface;

		for ( ; c ; c--, surf++)
		{
			// don't backface underwater surfaces, because they warp
			// TODO: ... not sure how to fix this --GM
			//if ( !(surf->flags & SURF_UNDERWATER) && ( (dot < 0) ^ !!(surf->flags & SURF_PLANEBACK)) )
			//	continue;		// wrong side

			// if sorting by texture, just store it out
			if (surf->flags & SURF_DRAWSKY) {
				surf->texturechain = skychain;
				skychain = surf;
			} else if (surf->flags & SURF_DRAWTURB) {
				surf->texturechain = waterchain;
				waterchain = surf;
			} else {
				//R_DrawSequentialPoly (surf);
			}
		}

	}
}



/*
=============
R_DrawWorld
=============
*/
void R_DrawWorld (void)
{
	entity_t	ent;
	int			i;
	const float mat_model[16] = {
		1.0f, 0.0f, 0.0f, 0.0f,
		0.0f, 1.0f, 0.0f, 0.0f,
		0.0f, 0.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f,
	};

	memset (&ent, 0, sizeof(ent));
	ent.model = cl.worldmodel;

	VectorCopy (r_refdef.vieworg, modelorg);

	currententity = &ent;

	// handle non-water/non-sky polygons
	R_RecursiveWorldNode (cl.worldmodel->nodes);
	// draw world model
	DrawBrushModel_Inner (mat_model, cl.worldmodel);

	DrawTextureChains ();
}


/*
===============
R_MarkLeaves
===============
*/
void R_MarkLeaves (void)
{
	byte	*vis;
	mnode_t	*node;
	int		i;
	byte	solid[4096];

	if (r_oldviewleaf == r_viewleaf && !r_novis.value)
		return;
	
	r_visframecount++;
	r_oldviewleaf = r_viewleaf;

	if (r_novis.value)
	{
		vis = solid;
		memset (solid, 0xff, (cl.worldmodel->numleafs+7)>>3);
	}
	else
		vis = Mod_LeafPVS (r_viewleaf, cl.worldmodel);
		
	for (i=0 ; i<cl.worldmodel->numleafs ; i++)
	{
		if (vis[i>>3] & (1<<(i&7)))
		{
			node = (mnode_t *)&cl.worldmodel->leafs[i+1];
			do
			{
				if (node->visframe == r_visframecount)
					break;
				node->visframe = r_visframecount;
				node = node->parent;
			} while (node);
		}
	}
}



/*
=============================================================================

  LIGHTMAP ALLOCATION

=============================================================================
*/

mvertex_t	*r_pcurrentvertbase;
model_t		*currentmodel;

int	nColinElim;

/*
================
BuildSurfaceDisplayList
================
*/
void BuildSurfaceDisplayList (msurface_t *fa, int *pnextvert, int *pnexttrivert)
{
	int		i, j, lindex, lnumverts, s_axis, t_axis;
	float		dist, lastdist, lzi, scale, u, v, frac;
	unsigned	mask;
	vec3_t		local, transformed;
	glpolyvert_t    tmpvert;
	medge_t		*pedges, *r_pedge;
	mplane_t	*pplane;
	int			vertpage, newverts, newpage, lastvert;
	qboolean	visible;
	float		*vec;
	float		s, t;
	glpoly_t	*poly;
	unsigned short	indices[100];
	texture_t	*tex;
	float		smin, smax, tmin, tmax, smid, tmid;
	int		vhi, vlo;

// reconstruct the polygon
	pedges = currentmodel->edges;
	lnumverts = fa->numedges;
	vertpage = 0;

	//
	// draw texture
	//
	poly = Hunk_Alloc (sizeof(glpoly_t) + (lnumverts-4) * VERTEXSTRIDE);
	poly->next = fa->polys;
	poly->flags = fa->flags;
	fa->polys = poly;
	poly->numverts = lnumverts;
	poly->firstvert = *pnextvert;
	poly->firsttrivert = *pnexttrivert;
	tex = fa->texinfo->texture;

	for (i=0 ; i<lnumverts ; i++)
	{
		lindex = currentmodel->surfedges[fa->firstedge + i];

		if (lindex > 0)
		{
			r_pedge = &pedges[lindex];
			vec = r_pcurrentvertbase[r_pedge->v[0]].position;
		}
		else
		{
			r_pedge = &pedges[-lindex];
			vec = r_pcurrentvertbase[r_pedge->v[1]].position;
		}
		s = DotProduct (vec, fa->texinfo->vecs[0]) + fa->texinfo->vecs[0][3];
		s /= tex->width;

		t = DotProduct (vec, fa->texinfo->vecs[1]) + fa->texinfo->vecs[1][3];
		t /= tex->height;

		VectorCopy (vec, poly->verts[i].v);
		poly->verts[i].tc[0][0] = s;
		poly->verts[i].tc[0][1] = t;

		//
		// lightmap texture coordinates
		//
		s = DotProduct (vec, fa->texinfo->vecs[0]) + fa->texinfo->vecs[0][3];
		s -= fa->texturemins[0];
		s += fa->light_s*16;
		s += 8;
		s /= BLOCK_WIDTH*16; //fa->texinfo->texture->width;

		t = DotProduct (vec, fa->texinfo->vecs[1]) + fa->texinfo->vecs[1][3];
		t -= fa->texturemins[1];
		t += fa->light_t*16;
		t += 8;
		t /= BLOCK_HEIGHT*16; //fa->texinfo->texture->height;

		poly->verts[i].tc[1][0] = s;
		poly->verts[i].tc[1][1] = t;

		poly->verts[i].style[0] = fa->styles[0];
		poly->verts[i].style[1] = fa->styles[1];
		poly->verts[i].style[2] = fa->styles[2];
		poly->verts[i].style[3] = fa->styles[3];

		if (tex->gl_texturenum == NULL) {
			poly->verts[i].tc_main_bounds[0] = 0.0f;
			poly->verts[i].tc_main_bounds[1] = 0.0f;
			poly->verts[i].tc_main_bounds[2] = 1.0f;
			poly->verts[i].tc_main_bounds[3] = 1.0f;
		} else {
			poly->verts[i].tc_main_bounds[0] = ((float)(tex->gl_texturenum->x0))/(float)(tex->gl_texturenum->atlas->width);
			poly->verts[i].tc_main_bounds[1] = ((float)(tex->gl_texturenum->y0))/(float)(tex->gl_texturenum->atlas->height);
			poly->verts[i].tc_main_bounds[2] = ((float)(tex->gl_texturenum->width))/(float)(tex->gl_texturenum->atlas->width);
			poly->verts[i].tc_main_bounds[3] = ((float)(tex->gl_texturenum->height))/(float)(tex->gl_texturenum->atlas->height);
		}
	}

	//
	// bring texcoords into range
	//
	for (j = 0; j < 2; j++)
	{
		// determine bounds
		smin = smax = poly->verts[0].tc[j][0];
		tmin = tmax = poly->verts[0].tc[j][1];
		for (i=1 ; i<lnumverts ; i++)
		{
			s = poly->verts[i].tc[j][0];
			t = poly->verts[i].tc[j][1];
			if (smin > s) { smin = s; }
			if (smax < s) { smax = s; }
			if (tmin > t) { tmin = t; }
			if (tmax < t) { tmax = t; }
		}
		smid = (smin + smax) / 2.0f;
		tmid = (tmin + tmax) / 2.0f;

		// apply bounds
		smid = floor(smid + 0.5);
		tmid = floor(tmid + 0.5);
		smin -= smid;
		smax -= smid;
		tmin -= tmid;
		tmax -= tmid;
		//Sys_Printf("tc range %f %f <- %f %f %f %f\n", smid, tmid, smin, tmin, smax, tmax);
		for (i=0 ; i<lnumverts ; i++)
		{
			poly->verts[i].tc[j][0] -= smid;
			poly->verts[i].tc[j][1] -= tmid;
		}
	}

	//
	// remove co-linear points - Ed
	//
	if (!gl_keeptjunctions.value && !(fa->flags & SURF_UNDERWATER) )
	{
		for (i = 0 ; i < lnumverts ; ++i)
		{
			vec3_t v1, v2;
			glpolyvert_t *prev, *this, *next;
			float f;

			prev = &poly->verts[(i + lnumverts - 1) % lnumverts];
			this = &poly->verts[i];
			next = &poly->verts[(i + 1) % lnumverts];

			VectorSubtract( this->v, prev->v, v1 );
			VectorNormalize( v1 );
			VectorSubtract( next->v, prev->v, v2 );
			VectorNormalize( v2 );

			// skip co-linear points
			#define COLINEAR_EPSILON 0.001
			if ((fabs( v1[0] - v2[0] ) <= COLINEAR_EPSILON) &&
				(fabs( v1[1] - v2[1] ) <= COLINEAR_EPSILON) && 
				(fabs( v1[2] - v2[2] ) <= COLINEAR_EPSILON))
			{
				int j;
				for (j = i + 1; j < lnumverts; ++j)
				{
					Q_memcpy(&poly->verts[j - 1], &poly->verts[j], sizeof(poly->verts[0]));
				}
				--lnumverts;
				++nColinElim;
				// retry next vertex next time, which is now current vertex
				--i;
			}
		}
	}
	poly->numverts = lnumverts;

	// Convert this into a triangle strip with ascending indices
	// I like having ascending vertex indices because it allows you to compute barycentric coordinates with gl_VertexID.
	// Also, strips are more useful than fans.
	// Example: 10-vertex polygon:
	//   0 1 2 3 4 5 6 7 8 9
	// needs to be ordered as
	//   0 1 9 2 8 3 7 4 6 5
	// Probably easiest to just insert. O(n^2) but n is pretty small (typically 4 - 2, no worse than 32 - 2?).
	//   0 1>2 3 4 5 6 7 8|9
	//   0 1 9 2>3 4 5 6 7|8
	//   0 1 9 2 8 3>4 5 6|7
	//   0 1 9 2 8 3 7 4>5|6
	//   0 1 9 2 8 3 7 4 6|5
	// And as for the 9-vertex case:
	//   0 1 2 3 4 5 6 7 8
	// needs to be ordered as
	//   0 1 8 2 7 3 6 4 5
	// inserted as:
	//   0 1>2 3 4 5 6 7|8
	//   0 1 8 2>3 4 5 6|7
	//   0 1 8 2 7 3>4 5|6
	//   0 1 8 2 7 3 6 4|5
	for (i = 2; i < lnumverts - 1; i += 2) {
		memcpy(&tmpvert, &poly->verts[lnumverts-1], sizeof(tmpvert));
		// Q_memmove isn't a thing, so here we go!
		memmove(&poly->verts[i+1], &poly->verts[i], sizeof(tmpvert)*(lnumverts-(i+1)));
		memcpy(&poly->verts[i], &tmpvert, sizeof(tmpvert));
	}

	// Upload the mesh data
	glBufferSubData(GL_ARRAY_BUFFER, VERTEXSTRIDE*poly->firstvert, VERTEXSTRIDE*poly->numverts, poly->verts);
	xtr_buffer_load(&base_xtr, 2, VERTEXSTRIDE*poly->firstvert, VERTEXSTRIDE*poly->numverts, poly->verts);
	*pnextvert += poly->numverts;
	poly->numtriverts = (lnumverts - 2) * 3;
	if (poly->numtriverts > sizeof(indices)/sizeof(indices[0])) {
		Sys_Error("Too many vertices for a face, please bump the limit higher!");
	}

	// Expand triangle strip into separate triangles
	// Make sure to swap 2 vertices as it alternates through so they can face the right way
	for (i = 0; i < lnumverts - 2; i++) {
		indices[(3*i)+0] = poly->firstvert + 0 + i;
		indices[(3*i)+1] = poly->firstvert + 1 + i + (i&1);
		indices[(3*i)+2] = poly->firstvert + 2 + i - (i&1);
	}
	glBufferSubData(GL_ELEMENT_ARRAY_BUFFER, sizeof(unsigned short)*(poly->firsttrivert), sizeof(unsigned short)*(poly->numtriverts), indices);
	xtr_buffer_load(&base_xtr, 3, sizeof(unsigned short)*(poly->firsttrivert), sizeof(unsigned short)*(poly->numtriverts), indices);
	*pnexttrivert += poly->numtriverts;
}

/*
========================
GL_CreateSurfaceLightmap
========================
*/
void GL_CreateSurfaceLightmap (msurface_t *surf)
{
	int		smax, tmax, s, t, l, i;
	byte	*base;

	if (surf->flags & (SURF_DRAWSKY|SURF_DRAWTURB))
		return;

	smax = (surf->extents[0]>>4)+1;
	tmax = (surf->extents[1]>>4)+1;

	Atlas_AllocBlock (&lightmap_atlas, smax, tmax, &surf->light_s, &surf->light_t);
	R_BuildLightMap (surf, lightmap_buf, smax, tmax);
	glTexSubImage2D (GL_TEXTURE_2D, 0, surf->light_s, surf->light_t, smax, tmax, GL_RGBA, GL_UNSIGNED_BYTE, lightmap_buf);
	xtr_texture_load_2d(&base_xtr, 1, surf->light_s, surf->light_t, smax, tmax, 4, smax*tmax*4, lightmap_buf);
}


/*
==================
GL_BuildLightmaps

Builds the lightmap texture
with all the surfaces from all brush models
==================
*/
void GL_BuildLightmaps (void)
{
	int		i, j;
	model_t	*m;
	int	vertex_count = 0;
	int	trivert_count = 0;
	int	max_surf_vertex_count = 0;
	glpolyvert_t	*rawvertbuf = NULL;
	int	nextvert = 0;
	int	nexttrivert = 0;

	r_framecount = 1;		// no dlightcache

	if (lightmap_atlas.gltex == 0) {
		Atlas_Init(&lightmap_atlas, BLOCK_WIDTH, BLOCK_HEIGHT, 0, 1);
	} else {
		Atlas_Clear(&lightmap_atlas);
	}

	glActiveTexture(GL_TEXTURE0 + 1);
	glBindTexture(GL_TEXTURE_2D, lightmap_atlas.gltex);

	for (j=1 ; j<MAX_MODELS ; j++) {
		m = cl.model_precache[j];
		if (!m)
			break;
		//if (m->name[0] == '*')
		//	continue;
		r_pcurrentvertbase = m->vertexes;
		currentmodel = m;
		for (i=0 ; i<m->nummodelsurfaces ; i++)
		{
			GL_CreateSurfaceLightmap (&m->surfaces[m->firstmodelsurface + i]);
		}

		for (i=m->firstmodelsurface ; i<m->firstmodelsurface + m->nummodelsurfaces ; i++)
		{
			if ( m->surfaces[i].flags & SURF_DRAWTURB )
				continue;
			if ( !Q_strcmp(m->surfaces[i].texinfo->texture->name, "trigger") )
				continue;
			vertex_count += m->surfaces[i].numedges;
			trivert_count += (m->surfaces[i].numedges - 2)*3;
			if (m->surfaces[i].numedges > max_surf_vertex_count) {
				max_surf_vertex_count = m->surfaces[i].numedges;
			}
		}
	}
	Sys_Printf("world vertices: %d\n", vertex_count);
	Sys_Printf("world triverts: %d\n", trivert_count);
	Sys_Printf("world vertices needed per surface: %d\n", max_surf_vertex_count);

	// Delete the old buffer so we have a fresh GL_STATIC_DRAW buffer
	// Otherwise we end up potentially breaking driver optimisations and we get complaints on the debug log
	xtr_buffer_deallocate(&base_xtr, 2);
	xtr_buffer_deallocate(&base_xtr, 3);
	glDeleteBuffers(1, &vbo_dlight);
	vbo_dlight = -1;
	glGenBuffers(1, &vbo_dlight);
	glDeleteBuffers(1, &vbo_dlight_indices);
	vbo_dlight_indices = -1;
	glGenBuffers(1, &vbo_dlight_indices);
	// Now re-bind the pointers
	glBindVertexArray(vao_dlight);
	glBindBuffer(GL_ARRAY_BUFFER, vbo_dlight);
	glBufferData(GL_ARRAY_BUFFER, VERTEXSTRIDE*vertex_count, NULL, GL_STATIC_DRAW);
	xtr_buffer_allocate(&base_xtr, 2, VERTEXSTRIDE*vertex_count, XTR_BUFFER_TYPE_VERTEX_ATTRIBUTES, XTR_ACCESS_HINT_DRAW_STATIC);
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, vbo_dlight_indices);
	glBufferData(GL_ELEMENT_ARRAY_BUFFER, sizeof(unsigned short)*trivert_count, NULL, GL_STATIC_DRAW);
	xtr_buffer_allocate(&base_xtr, 3, sizeof(unsigned short)*trivert_count, XTR_BUFFER_TYPE_VERTEX_INDICES, XTR_ACCESS_HINT_DRAW_STATIC);
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
	glVertexAttribPointer(sprog_dlight_attribs.i_std_vertex, 3, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->v));
	glVertexAttribPointer(sprog_dlight_attribs.i_tc_main, 2, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc[0]));
	glVertexAttribPointer(sprog_dlight_attribs.i_tc_lightmap, 2, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc[1]));
	glVertexAttribIPointer(sprog_dlight_attribs.i_light_style, 4, GL_UNSIGNED_INT, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->style));
	glVertexAttribPointer(sprog_dlight_attribs.i_tc_main_bounds, 4, GL_FLOAT, GL_FALSE, VERTEXSTRIDE, (void *)&(((glpolyvert_t *)0)->tc_main_bounds));
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glBindVertexArray(0);

	glBindBuffer(GL_ARRAY_BUFFER, vbo_dlight);
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, vbo_dlight_indices);
	for (j=1 ; j<MAX_MODELS ; j++) {
		m = cl.model_precache[j];
		if (!m)
			break;
		//if (m->name[0] == '*')
		//	continue;
		r_pcurrentvertbase = m->vertexes;
		currentmodel = m;
		m->gl_firsttrivert = nexttrivert;
		for (i=m->firstmodelsurface ; i<m->firstmodelsurface + m->nummodelsurfaces ; i++)
		{
			if ( m->surfaces[i].flags & SURF_DRAWTURB )
				continue;
			if ( !Q_strcmp(m->surfaces[i].texinfo->texture->name, "trigger") )
				continue;
			// Sys_Printf("texinfo \"%s\"\n", m->surfaces[i].texinfo->texture->name);
			BuildSurfaceDisplayList (&m->surfaces[i], &nextvert, &nexttrivert);
		}
		m->gl_numtriverts = nexttrivert - m->gl_firsttrivert;
		Sys_Printf("model \"%s\" %d %d\n", m->name, m->gl_firsttrivert, m->gl_numtriverts);
	}
	glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	glActiveTexture(GL_TEXTURE0 + 0);

}
