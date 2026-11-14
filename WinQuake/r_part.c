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

#include "quakedef.h"
#include "r_local.h"

int		ramp1[8] = {0x6f, 0x6d, 0x6b, 0x69, 0x67, 0x65, 0x63, 0x61};
int		ramp2[8] = {0x6f, 0x6e, 0x6d, 0x6c, 0x6b, 0x6a, 0x68, 0x66};
int		ramp3[8] = {0x6d, 0x6b, 6, 5, 4, 3};

int next_free_part[MAX_PARTICLES];
int first_free_part = -1;

particle_t	*particles;
int			r_numparticles;

vec3_t			r_pright, r_pup, r_ppn;

extern	cvar_t	sv_gravity;


/*
===============
R_InitParticles
===============
*/
void R_InitParticles (void)
{
	int		i;

	i = COM_CheckParm ("-particles");

	if (i)
	{
		r_numparticles = (int)(Q_atoi(com_argv[i+1]));
		if (r_numparticles < ABSOLUTE_MIN_PARTICLES)
			r_numparticles = ABSOLUTE_MIN_PARTICLES;
	}
	else
	{
		r_numparticles = MAX_PARTICLES;
	}

	for (i = 0; i < MAX_PARTICLES; i++) {
		next_free_part[i] = -1;
	}
	for (i = 0; i < r_numparticles-1; i++) {
		next_free_part[i] = i+1;
	}
	first_free_part = 0;

	particles = (particle_t *)
			Hunk_AllocName (r_numparticles * sizeof(particle_t), "particles");
}


/*
===============
AllocParticle

Returns the index of an available particle, or -1 if none available.
===============
*/
int AllocParticle (void)
{
	int	fi;
	int	i;

	fi = first_free_part;
	if (fi < 0) {
		return -1;
	}
	first_free_part = next_free_part[fi];
	next_free_part[fi] = -2; // Claimed
	for (i = 0; i < 3; i++) {
		va_part[(fi*3)+i].starttime = cl.time;
	}
	return fi;
}


/*
===============
CommitParticle

Commits the particle at the given particle index to the GPU.
===============
*/
void CommitParticle (int pidx)
{
	particle_t	*p;
	float		scale;
	int		i, j;
	byte		*color;
	vec3_t		up, right;
	float		grav;

	p = &particles[pidx];

	VectorScale (vup, 1.5, up);
	VectorScale (vright, 1.5, right);

	grav = sv_gravity.value * 0.05;

	// hack a scale up to keep particles from disapearing
	// FIXME: Get this working properly again, or handle it sanely --GM
	scale = (p->org[0] - r_origin[0])*vpn[0] + (p->org[1] - r_origin[1])*vpn[1]
		+ (p->org[2] - r_origin[2])*vpn[2];
	if (scale < 20)
		scale = 1;
	else
		scale = 1 + scale * 0.004;

	color = (byte *)&d_8to24table[(int)p->color];
	for (i = 0; i < 3; i++) {
		va_part[(pidx*3)+0].org0[i] = p->org[i];
		va_part[(pidx*3)+1].org0[i] = p->org[i] + up[i]*scale;
		va_part[(pidx*3)+2].org0[i] = p->org[i] + right[i]*scale;
		for (j = 0; j < 3; j++) {
			va_part[(pidx*3)+j].c[i] = ((float)(color[i]))/255.0f;
			va_part[(pidx*3)+j].vel0[i] = p->vel[i];
		}

		va_part[(pidx*3)+i].grav = 0.0f;
		for (j = 0; j < 3; j++) {
			// FIXME: Get `explode` working in the shader --GM
			va_part[(pidx*3)+i].explode[j] = 0.0f;
			switch (p->type)
			{
			case pt_static: break;
			case pt_fire:
				va_part[(pidx*3)+i].grav = grav;
				break;
			case pt_explode:
				va_part[(pidx*3)+i].explode[j] = 4.0f;
				va_part[(pidx*3)+i].grav = -grav;
				break;
			case pt_explode2:
				va_part[(pidx*3)+i].explode[j] = -1.0f;
				va_part[(pidx*3)+i].grav = -grav;
				break;
			case pt_blob:
				va_part[(pidx*3)+i].explode[j] = -4.0f;
				va_part[(pidx*3)+i].grav = -grav;
				break;
			case pt_blob2:
				va_part[(pidx*3)+i].explode[j] = (j < 2 ? -4.0f : 0.0f);
				va_part[(pidx*3)+i].grav = -grav;
				break;
			case pt_grav:
			case pt_slowgrav:
				va_part[(pidx*3)+i].grav = -grav;
				break;
			}
		}
	}
	va_part[(pidx*3)+0].tc[0] = 0.0f;
	va_part[(pidx*3)+0].tc[1] = 0.0f;
	va_part[(pidx*3)+1].tc[0] = 1.0f;
	va_part[(pidx*3)+1].tc[1] = 0.0f;
	va_part[(pidx*3)+2].tc[0] = 0.0f;
	va_part[(pidx*3)+2].tc[1] = 1.0f;
	for (i = 0; i < 3; i++) {
		va_part[(pidx*3)+i].deadtime = p->die;
	}
}


/*
===============
R_EntityParticles
===============
*/

#define NUMVERTEXNORMALS	162
extern	float	r_avertexnormals[NUMVERTEXNORMALS][3];
vec3_t	avelocities[NUMVERTEXNORMALS];
float	beamlength = 16;
vec3_t	avelocity = {23, 7, 3};
float	partstep = 0.01;
float	timescale = 0.01;

void R_EntityParticles (entity_t *ent)
{
	int			count;
	int			i;
	int		fi;
	particle_t	*p;
	float		angle;
	float		sr, sp, sy, cr, cp, cy;
	vec3_t		forward;
	float		dist;
	
	dist = 64;
	count = 50;

	if (!avelocities[0][0]) {
		for (i=0 ; i<NUMVERTEXNORMALS*3 ; i++) {
			avelocities[0][i] = (rand()&255) * 0.01;
		}
	}


	for (i=0 ; i<NUMVERTEXNORMALS ; i++)
	{
		angle = cl.time * avelocities[i][0];
		sy = sin(angle);
		cy = cos(angle);
		angle = cl.time * avelocities[i][1];
		sp = sin(angle);
		cp = cos(angle);
		angle = cl.time * avelocities[i][2];
		sr = sin(angle);
		cr = cos(angle);
	
		forward[0] = cp*cy;
		forward[1] = cp*sy;
		forward[2] = -sp;

		fi = AllocParticle();
		if (fi < 0) {
			return;
		}
		p = &particles[fi];

		p->die = cl.time + 0.01;
		p->color = 0x6f;
		p->type = pt_explode;
		
		p->org[0] = ent->origin[0] + r_avertexnormals[i][0]*dist + forward[0]*beamlength;			
		p->org[1] = ent->origin[1] + r_avertexnormals[i][1]*dist + forward[1]*beamlength;			
		p->org[2] = ent->origin[2] + r_avertexnormals[i][2]*dist + forward[2]*beamlength;			
		CommitParticle(fi);
	}
}


/*
===============
R_ClearParticles
===============
*/
void R_ClearParticles (void)
{
	int		i;
	
	for (i = 0; i < r_numparticles; i++) {
		particles[i].die = cl.time;
	}
	for (i = 0; i < r_numparticles-1; i++) {
		next_free_part[i] = i+1;
	}
	next_free_part[r_numparticles-1] = -1;
	first_free_part = 0;
}


void R_ReadPointFile_f (void)
{
	FILE	*f;
	vec3_t	org;
	int		r;
	int		c;
	int		fi;
	particle_t	*p;
	char	name[MAX_OSPATH];
	
	sprintf (name,"maps/%s.pts", sv.name);

	COM_FOpenFile (name, &f);
	if (!f)
	{
		Con_Printf ("couldn't open %s\n", name);
		return;
	}
	
	Con_Printf ("Reading %s...\n", name);
	c = 0;
	for ( ;; )
	{
		r = fscanf (f,"%f %f %f\n", &org[0], &org[1], &org[2]);
		if (r != 3)
			break;
		c++;

		fi = AllocParticle();
		if (fi < 0)
		{
			Con_Printf ("Not enough free particles\n");
			break;
		}
		p = &particles[fi];
		
		p->die = 99999;
		p->color = (-c)&15;
		p->type = pt_static;
		VectorCopy (vec3_origin, p->vel);
		VectorCopy (org, p->org);
		CommitParticle(fi);
	}

	fclose (f);
	Con_Printf ("%i points read\n", c);
}

/*
===============
R_ParseParticleEffect

Parse an effect out of the server message
===============
*/
void R_ParseParticleEffect (void)
{
	vec3_t		org, dir;
	int			i, count, msgcount, color;
	
	for (i=0 ; i<3 ; i++)
		org[i] = MSG_ReadCoord ();
	for (i=0 ; i<3 ; i++)
		dir[i] = MSG_ReadChar () * (1.0/16);
	msgcount = MSG_ReadByte ();
	color = MSG_ReadByte ();

if (msgcount == 255)
	count = 1024;
else
	count = msgcount;
	
	R_RunParticleEffect (org, dir, color, count);
}
	
/*
===============
R_ParticleExplosion

===============
*/
void R_ParticleExplosion (vec3_t org)
{
	int			i, j;
	int			fi;
	particle_t	*p;
	
	for (i=0 ; i<1024 ; i++)
	{
		fi = AllocParticle();
		if (fi < 0) {
			return;
		}
		p = &particles[fi];

		p->die = cl.time + 5;
		p->color = ramp1[0];
		p->ramp = rand()&3;
		if (i & 1)
		{
			p->type = pt_explode;
			for (j=0 ; j<3 ; j++)
			{
				p->org[j] = org[j] + ((rand()%32)-16);
				p->vel[j] = (rand()%512)-256;
			}
		}
		else
		{
			p->type = pt_explode2;
			for (j=0 ; j<3 ; j++)
			{
				p->org[j] = org[j] + ((rand()%32)-16);
				p->vel[j] = (rand()%512)-256;
			}
		}
		CommitParticle(fi);
	}
}

/*
===============
R_ParticleExplosion2

===============
*/
void R_ParticleExplosion2 (vec3_t org, int colorStart, int colorLength)
{
	int			i, j;
	int			fi;
	particle_t	*p;
	int			colorMod = 0;

	for (i=0; i<512; i++)
	{
		fi = AllocParticle();
		if (fi < 0) {
			return;
		}
		p = &particles[fi];

		p->die = cl.time + 0.3;
		p->color = colorStart + (colorMod % colorLength);
		colorMod++;

		p->type = pt_blob;
		for (j=0 ; j<3 ; j++)
		{
			p->org[j] = org[j] + ((rand()%32)-16);
			p->vel[j] = (rand()%512)-256;
		}
		CommitParticle(fi);
	}
}

/*
===============
R_BlobExplosion

===============
*/
void R_BlobExplosion (vec3_t org)
{
	int			i, j;
	int			fi;
	particle_t	*p;
	
	for (i=0 ; i<1024 ; i++)
	{
		fi = AllocParticle();
		if (fi < 0) {
			return;
		}
		p = &particles[fi];

		p->die = cl.time + 1 + (rand()&8)*0.05;

		if (i & 1)
		{
			p->type = pt_blob;
			p->color = 66 + rand()%6;
			for (j=0 ; j<3 ; j++)
			{
				p->org[j] = org[j] + ((rand()%32)-16);
				p->vel[j] = (rand()%512)-256;
			}
		}
		else
		{
			p->type = pt_blob2;
			p->color = 150 + rand()%6;
			for (j=0 ; j<3 ; j++)
			{
				p->org[j] = org[j] + ((rand()%32)-16);
				p->vel[j] = (rand()%512)-256;
			}
		}
		CommitParticle(fi);
	}
}

/*
===============
R_RunParticleEffect

===============
*/
void R_RunParticleEffect (vec3_t org, vec3_t dir, int color, int count)
{
	int			i, j;
	int			fi;
	particle_t	*p;
	
	for (i=0 ; i<count ; i++)
	{
		fi = AllocParticle();
		if (fi < 0) {
			return;
		}
		p = &particles[fi];

		if (count == 1024)
		{	// rocket explosion
			p->die = cl.time + 5;
			p->color = ramp1[0];
			p->ramp = rand()&3;
			if (i & 1)
			{
				p->type = pt_explode;
				for (j=0 ; j<3 ; j++)
				{
					p->org[j] = org[j] + ((rand()%32)-16);
					p->vel[j] = (rand()%512)-256;
				}
			}
			else
			{
				p->type = pt_explode2;
				for (j=0 ; j<3 ; j++)
				{
					p->org[j] = org[j] + ((rand()%32)-16);
					p->vel[j] = (rand()%512)-256;
				}
			}
		}
		else
		{
			p->die = cl.time + 0.1*(rand()%5);
			p->color = (color&~7) + (rand()&7);
			p->type = pt_slowgrav;
			for (j=0 ; j<3 ; j++)
			{
				p->org[j] = org[j] + ((rand()&15)-8);
				p->vel[j] = dir[j]*15;// + (rand()%300)-150;
			}
		}
		CommitParticle(fi);
	}
}


/*
===============
R_LavaSplash

===============
*/
void R_LavaSplash (vec3_t org)
{
	int			i, j, k;
	int			fi;
	particle_t	*p;
	float		vel;
	vec3_t		dir;

	for (i=-16 ; i<16 ; i++)
		for (j=-16 ; j<16 ; j++)
			for (k=0 ; k<1 ; k++)
			{
				fi = AllocParticle();
				if (fi < 0) {
					return;
				}
				p = &particles[fi];
		
				p->die = cl.time + 2 + (rand()&31) * 0.02;
				p->color = 224 + (rand()&7);
				p->type = pt_slowgrav;
				
				dir[0] = j*8 + (rand()&7);
				dir[1] = i*8 + (rand()&7);
				dir[2] = 256;
	
				p->org[0] = org[0] + dir[0];
				p->org[1] = org[1] + dir[1];
				p->org[2] = org[2] + (rand()&63);
	
				VectorNormalize (dir);						
				vel = 50 + (rand()&63);
				VectorScale (dir, vel, p->vel);
				CommitParticle(fi);
			}
}

/*
===============
R_TeleportSplash

===============
*/
void R_TeleportSplash (vec3_t org)
{
	int			i, j, k;
	int			fi;
	particle_t	*p;
	float		vel;
	vec3_t		dir;

	for (i=-16 ; i<16 ; i+=4)
		for (j=-16 ; j<16 ; j+=4)
			for (k=-24 ; k<32 ; k+=4)
			{
				fi = AllocParticle();
				if (fi < 0) {
					return;
				}
				p = &particles[fi];
		
				p->die = cl.time + 0.2 + (rand()&7) * 0.02;
				p->color = 7 + (rand()&7);
				p->type = pt_slowgrav;
				
				dir[0] = j*8;
				dir[1] = i*8;
				dir[2] = k*8;
	
				p->org[0] = org[0] + i + (rand()&3);
				p->org[1] = org[1] + j + (rand()&3);
				p->org[2] = org[2] + k + (rand()&3);
	
				VectorNormalize (dir);						
				vel = 50 + (rand()&63);
				VectorScale (dir, vel, p->vel);
				CommitParticle(fi);
			}
}

void R_RocketTrail (vec3_t start, vec3_t end, int type)
{
	vec3_t		vec;
	float		len;
	int			j;
	int			fi;
	particle_t	*p;
	int			dec;
	static int	tracercount;

	VectorSubtract (end, start, vec);
	len = VectorNormalize (vec);
	if (type < 128)
		dec = 3;
	else
	{
		dec = 1;
		type -= 128;
	}

	while (len > 0)
	{
		len -= dec;

		fi = AllocParticle();
		if (fi < 0) {
			return;
		}
		p = &particles[fi];
		
		VectorCopy (vec3_origin, p->vel);
		p->die = cl.time + 2;

		switch (type)
		{
			case 0:	// rocket trail
				p->ramp = (rand()&3);
				p->color = ramp3[(int)p->ramp];
				p->type = pt_fire;
				for (j=0 ; j<3 ; j++)
					p->org[j] = start[j] + ((rand()%6)-3);
				break;

			case 1:	// smoke smoke
				p->ramp = (rand()&3) + 2;
				p->color = ramp3[(int)p->ramp];
				p->type = pt_fire;
				for (j=0 ; j<3 ; j++)
					p->org[j] = start[j] + ((rand()%6)-3);
				break;

			case 2:	// blood
				p->type = pt_grav;
				p->color = 67 + (rand()&3);
				for (j=0 ; j<3 ; j++)
					p->org[j] = start[j] + ((rand()%6)-3);
				break;

			case 3:
			case 5:	// tracer
				p->die = cl.time + 0.5;
				p->type = pt_static;
				if (type == 3)
					p->color = 52 + ((tracercount&4)<<1);
				else
					p->color = 230 + ((tracercount&4)<<1);
			
				tracercount++;

				VectorCopy (start, p->org);
				if (tracercount & 1)
				{
					p->vel[0] = 30*vec[1];
					p->vel[1] = 30*-vec[0];
				}
				else
				{
					p->vel[0] = 30*-vec[1];
					p->vel[1] = 30*vec[0];
				}
				break;

			case 4:	// slight blood
				p->type = pt_grav;
				p->color = 67 + (rand()&3);
				for (j=0 ; j<3 ; j++)
					p->org[j] = start[j] + ((rand()%6)-3);
				len -= 3;
				break;

			case 6:	// voor trail
				p->color = 9*16 + 8 + (rand()&3);
				p->type = pt_static;
				p->die = cl.time + 0.3;
				for (j=0 ; j<3 ; j++)
					p->org[j] = start[j] + ((rand()&15)-8);
				break;
		}
		

		VectorAdd (start, vec, start);
		CommitParticle(fi);
	}
}


/*
===============
R_DrawParticles
===============
*/
void R_DrawParticles (void)
{
	particle_t	*p;
	byte		*color;
	//float		grav;
	int		i, j;
	int		pidx;
	float		time2, time3;
	float		time1;
	//float		dvel;
	float		frametime;

	frametime = cl.time - cl.oldtime;
	time3 = frametime * 15;
	time2 = frametime * 10; // 15;
	time1 = frametime * 5;
	//grav = frametime * sv_gravity.value * 0.05;
	//dvel = 4*frametime;
	
	for (pidx = 0; pidx < r_numparticles; pidx++)
	{
		// Skip dead particles
		if (next_free_part[pidx] != -2) {
			continue;
		}
		p = &particles[pidx];
		if (p->die < cl.time) {
			next_free_part[pidx] = first_free_part;
			first_free_part = pidx;
			// Just in case we killed it early
			for (i = 0; i < 3; i++) {
				va_part[(pidx*3)+i].deadtime = p->die;
			}
			continue;
		}

		// TODO: Move colour ramps to the shader --GM
		color = (byte *)&d_8to24table[(int)p->color];
		for (i = 0; i < 3; i++) {
			for (j = 0; j < 3; j++) {
				va_part[(pidx*3)+j].c[i] = ((float)(color[i]))/255.0f;
			}
		}

		switch (p->type)
		{
		case pt_static:
			break;
		case pt_fire:
			p->ramp += time1;
			if (p->ramp >= 6)
				p->die = -1;
			else
				p->color = ramp3[(int)p->ramp];
			//p->vel[2] += grav;
			break;

		case pt_explode:
			p->ramp += time2;
			if (p->ramp >=8)
				p->die = -1;
			else
				p->color = ramp1[(int)p->ramp];
			//for (i=0 ; i<3 ; i++) p->vel[i] += p->vel[i]*4*frametime;
			//p->vel[2] -= grav;
			break;

		case pt_explode2:
			p->ramp += time3;
			if (p->ramp >=8)
				p->die = -1;
			else
				p->color = ramp2[(int)p->ramp];
			//for (i=0 ; i<3 ; i++) p->vel[i] -= p->vel[i]*frametime;
			//p->vel[2] -= grav;
			break;

		case pt_blob:
			//for (i=0 ; i<3 ; i++) p->vel[i] += p->vel[i]*4*frametime;
			//p->vel[2] -= grav;
			break;

		case pt_blob2:
			//for (i=0 ; i<2 ; i++) p->vel[i] -= p->vel[i]*4*frametime;
			//p->vel[2] -= grav;
			break;

		case pt_grav:
		case pt_slowgrav:
			//p->vel[2] -= grav;
			break;
		}
	}

	glBindBuffer(GL_ARRAY_BUFFER, vbo_part);
	glBufferSubData(GL_ARRAY_BUFFER, 0, sizeof(va_part[0])*3*r_numparticles, va_part);
	glBindBuffer(GL_ARRAY_BUFFER, 0);

	glBindVertexArray(vao_part);
	GLSL_UseShader(sprog_part);
	glUniformMatrix4fv(sprog_part_uniforms.mtx_proj, 1, GL_FALSE, r_proj_3d_matrix);
	glUniformMatrix4fv(sprog_part_uniforms.mtx_mv, 1, GL_FALSE, r_world_matrix);
	glUniform1f(sprog_part_uniforms.realtime, cl.time);
	glBindTexture(GL_TEXTURE_2D, particletexture);
	glEnable (GL_BLEND);
	glTexEnvf(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_MODULATE);

	glDrawArrays(GL_TRIANGLES, 0, r_numparticles*3);

	glDisable (GL_BLEND);
	glTexEnvf(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_REPLACE);
	GLSL_DefaultShader();
	glBindVertexArray(0);
}

