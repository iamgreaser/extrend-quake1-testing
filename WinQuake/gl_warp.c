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
// gl_warp.c -- sky and water polygons

#include "quakedef.h"

extern GLuint kludge_vao_water;
extern GLuint kludge_vbo_water;
extern GLuint kludge_vao_sky;
extern GLuint kludge_vbo_sky;

extern	model_t	*loadmodel;

extern int		skytexturenum;

int		solidskytexture;
int		alphaskytexture;
float	speedscale[2];		// for top sky and bottom sky

msurface_t	*warpface;

extern cvar_t gl_subdivide_size;

void BoundPoly (int numverts, float *verts, vec3_t mins, vec3_t maxs)
{
	int		i, j;
	float	*v;

	mins[0] = mins[1] = mins[2] = 9999;
	maxs[0] = maxs[1] = maxs[2] = -9999;
	v = verts;
	for (i=0 ; i<numverts ; i++)
		for (j=0 ; j<3 ; j++, v++)
		{
			if (*v < mins[j])
				mins[j] = *v;
			if (*v > maxs[j])
				maxs[j] = *v;
		}
}

void SubdividePolygon (int numverts, float *verts)
{
	int		i, j, k;
	vec3_t	mins, maxs;
	float	m;
	float	*v;
	vec3_t	front[64], back[64];
	int		f, b;
	float	dist[64];
	float	frac;
	glpoly_t	*poly;
	float	s, t;

	if (numverts > 60)
		Sys_Error ("numverts = %i", numverts);

	BoundPoly (numverts, verts, mins, maxs);

	for (i=0 ; i<3 ; i++)
	{
		m = (mins[i] + maxs[i]) * 0.5;
		m = gl_subdivide_size.value * floor (m/gl_subdivide_size.value + 0.5);
		if (maxs[i] - m < 8)
			continue;
		if (m - mins[i] < 8)
			continue;

		// cut it
		v = verts + i;
		for (j=0 ; j<numverts ; j++, v+= 3)
			dist[j] = *v - m;

		// wrap cases
		dist[j] = dist[0];
		v-=i;
		VectorCopy (verts, v);

		f = b = 0;
		v = verts;
		for (j=0 ; j<numverts ; j++, v+= 3)
		{
			if (dist[j] >= 0)
			{
				VectorCopy (v, front[f]);
				f++;
			}
			if (dist[j] <= 0)
			{
				VectorCopy (v, back[b]);
				b++;
			}
			if (dist[j] == 0 || dist[j+1] == 0)
				continue;
			if ( (dist[j] > 0) != (dist[j+1] > 0) )
			{
				// clip point
				frac = dist[j] / (dist[j] - dist[j+1]);
				for (k=0 ; k<3 ; k++)
					front[f][k] = back[b][k] = v[k] + frac*(v[3+k] - v[k]);
				f++;
				b++;
			}
		}

		SubdividePolygon (f, front[0]);
		SubdividePolygon (b, back[0]);
		return;
	}

	poly = Hunk_Alloc (sizeof(glpoly_t) + (numverts-4) * VERTEXSTRIDE);
	poly->next = warpface->polys;
	warpface->polys = poly;
	poly->numverts = numverts;
	for (i=0 ; i<numverts ; i++, verts+= 3)
	{
		VectorCopy (verts, poly->verts[i].v);
		s = DotProduct (verts, warpface->texinfo->vecs[0]);
		t = DotProduct (verts, warpface->texinfo->vecs[1]);
		poly->verts[i].tc[0][0] = s;
		poly->verts[i].tc[0][1] = t;
	}
}

/*
================
GL_SubdivideSurface

Breaks a polygon up along axial 64 unit
boundaries so that turbulent and sky warps
can be done reasonably.
================
*/
void GL_SubdivideSurface (msurface_t *fa)
{
	vec3_t		verts[64];
	int			numverts;
	int			i;
	int			lindex;
	float		*vec;
	texture_t	*t;

	warpface = fa;

	//
	// convert edges back to a normal polygon
	//
	numverts = 0;
	for (i=0 ; i<fa->numedges ; i++)
	{
		lindex = loadmodel->surfedges[fa->firstedge + i];

		if (lindex > 0)
			vec = loadmodel->vertexes[loadmodel->edges[lindex].v[0]].position;
		else
			vec = loadmodel->vertexes[loadmodel->edges[-lindex].v[1]].position;
		VectorCopy (vec, verts[numverts]);
		numverts++;
	}

	SubdividePolygon (numverts, verts[0]);
}

//=========================================================

/*
=================
R_BuildWaterChainMesh

Allocates and fills the contents of the water polygon VBO
=================
*/
void R_BuildWaterChainMesh(msurface_t *s, int *ptotalverts)
{
	msurface_t	*fa;
	glpoly_t	*p;
	int		i;
	int		totalverts = 0;
	int		vertidx = 0;

	// Measure
	for (fa=s ; fa ; fa=fa->texturechain) {
		for (p=fa->polys ; p ; p=p->next) {
			totalverts += (p->numverts-2)*3;
		}
	}

	// Allocate
	glBindBuffer(GL_ARRAY_BUFFER, kludge_vbo_water);
	glBufferData(GL_ARRAY_BUFFER, VERTEXSTRIDE*totalverts, NULL, GL_STATIC_DRAW);

	// Fill
	for (fa=s ; fa ; fa=fa->texturechain) {
		for (p=fa->polys ; p ; p=p->next) {
			for (i = 2; i < p->numverts; i++) {
				glBufferSubData(GL_ARRAY_BUFFER, VERTEXSTRIDE*vertidx, VERTEXSTRIDE*1, &p->verts[0]);
				vertidx += 1;
				glBufferSubData(GL_ARRAY_BUFFER, VERTEXSTRIDE*vertidx, VERTEXSTRIDE*2, &p->verts[i-1]);
				vertidx += 2;
			}
		}
	}
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	*ptotalverts = totalverts;
}

/*
=============
EmitWaterPolys

Does a water warp on the pre-fragmented glpoly_t chain
=============
*/
void EmitWaterPolys (msurface_t *fa)
{
	int totalverts = 0;

	R_BuildWaterChainMesh(fa, &totalverts);

	glBindVertexArray(kludge_vao_water);
	GLSL_UseShader(sprog_water);
	glDrawArrays(GL_TRIANGLES, 0, totalverts);
	GLSL_DefaultShader();
	glBindVertexArray(0);
}




/*
=================
R_BuildSkyChainMesh

Allocates and fills the contents of the sky polygon VBO
=================
*/
void R_BuildSkyChainMesh(msurface_t *s, int *ptotalverts)
{
	msurface_t	*fa;
	glpoly_t	*p;
	int		i;
	int		totalverts = 0;
	int		vertidx = 0;

	// Measure
	for (fa=s ; fa ; fa=fa->texturechain) {
		for (p=fa->polys ; p ; p=p->next) {
			totalverts += (p->numverts-2)*3;
		}
	}

	// Allocate
	glBindBuffer(GL_ARRAY_BUFFER, kludge_vbo_sky);
	glBufferData(GL_ARRAY_BUFFER, VERTEXSTRIDE*totalverts, NULL, GL_STATIC_DRAW);

	// Fill
	for (fa=s ; fa ; fa=fa->texturechain) {
		for (p=fa->polys ; p ; p=p->next) {
			for (i = 2; i < p->numverts; i++) {
				glBufferSubData(GL_ARRAY_BUFFER, VERTEXSTRIDE*vertidx, VERTEXSTRIDE*1, &p->verts[0]);
				vertidx += 1;
				glBufferSubData(GL_ARRAY_BUFFER, VERTEXSTRIDE*vertidx, VERTEXSTRIDE*2, &p->verts[i-1]);
				vertidx += 2;
			}
		}
	}
	glBindBuffer(GL_ARRAY_BUFFER, 0);
	*ptotalverts = totalverts;
}

/*
=================
R_DrawSkyChain
=================
*/
void R_DrawSkyChain (msurface_t *s)
{
	int totalverts = 0;

	R_BuildSkyChainMesh(s, &totalverts);

	speedscale[0] = realtime*8;
	speedscale[0] -= (int)speedscale[0] & ~127 ;
	speedscale[1] = realtime*16;
	speedscale[1] -= (int)speedscale[1] & ~127 ;

	GLSL_UseShader(sprog_sky);
	glBindVertexArray(kludge_vao_sky);

	glUniformMatrix4fv(sprog_sky_uniforms.mtx_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_sky_uniforms.mtx_mv, 1, GL_FALSE, r_world_matrix);
	glUniform1fv(sprog_sky_uniforms.speedscale, 2, speedscale);
	glUniform3fv(sprog_sky_uniforms.r_origin, 1, r_origin);

	glActiveTexture(GL_TEXTURE0 + 1);
	glBindTexture(GL_TEXTURE_2D, alphaskytexture);
	glEnable(GL_TEXTURE_2D);
	glTexEnvf(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_DECAL);
	glActiveTexture(GL_TEXTURE0 + 0);
	glBindTexture(GL_TEXTURE_2D, solidskytexture);

	glDrawArrays(GL_TRIANGLES, 0, totalverts);

	glActiveTexture(GL_TEXTURE0 + 1);
	glTexEnvf(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_REPLACE);
	glDisable(GL_TEXTURE_2D);
	glActiveTexture(GL_TEXTURE0 + 0);

	glBindVertexArray(0);
	GLSL_DefaultShader();
}

/*
=============
R_InitSky

A sky texture is 256*128, with the right side being a masked overlay
==============
*/
void R_InitSky (texture_t *mt)
{
	int			i, j, p;
	byte		*src;
	unsigned	trans[128*128];
	unsigned	transpix;
	int			r, g, b;
	unsigned	*rgba;

	src = (byte *)mt + mt->offsets[0];

	// make an average value for the back to avoid
	// a fringe on the top level

	r = g = b = 0;
	for (i=0 ; i<128 ; i++)
		for (j=0 ; j<128 ; j++)
		{
			p = src[i*256 + j + 128];
			rgba = &d_8to24table[p];
			trans[(i*128) + j] = *rgba;
			r += ((byte *)rgba)[0];
			g += ((byte *)rgba)[1];
			b += ((byte *)rgba)[2];
		}

	((byte *)&transpix)[0] = r/(128*128);
	((byte *)&transpix)[1] = g/(128*128);
	((byte *)&transpix)[2] = b/(128*128);
	((byte *)&transpix)[3] = 0;


	if (!solidskytexture) {
		glGenTextures(1, &solidskytexture);
	}
	glBindTexture(GL_TEXTURE_2D, solidskytexture );
	glTexImage2D (GL_TEXTURE_2D, 0, GL_RGBA, 128, 128, 0, GL_RGBA, GL_UNSIGNED_BYTE, trans);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);


	for (i=0 ; i<128 ; i++)
		for (j=0 ; j<128 ; j++)
		{
			p = src[i*256 + j];
			if (p == 0)
				trans[(i*128) + j] = transpix;
			else
				trans[(i*128) + j] = d_8to24table[p];
		}

	if (!alphaskytexture) {
		glGenTextures(1, &alphaskytexture);
	}
	glBindTexture(GL_TEXTURE_2D, alphaskytexture);
	glTexImage2D (GL_TEXTURE_2D, 0, GL_RGBA, 128, 128, 0, GL_RGBA, GL_UNSIGNED_BYTE, trans);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
}

