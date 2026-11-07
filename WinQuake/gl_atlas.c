// Texture atlas management.

#include "quakedef.h"

#define EXPECTED_EXTRA_MIP_LEVELS 3

/*
===============
Atlas_Init

Creates a texture atlas to fill with subtextures.
===============
*/
void Atlas_Init(texatlas_t *atlas, unsigned int width, unsigned int height) {
	if (atlas->gltex != 0) {
		glDeleteTextures(1, &(atlas->gltex));
		atlas->gltex = 0;
		free(atlas->allocated);
		atlas->allocated = NULL;
	}
	memset(atlas, 0, sizeof(*atlas));
	atlas->width = width;
	atlas->height = height;
	glGenTextures(1, &(atlas->gltex));
	atlas->allocated = malloc(sizeof(atlas->allocated[0])*atlas->width);
	memset(atlas->allocated, 0, sizeof(atlas->allocated[0])*atlas->width);
}

/*
===============
Atlas_Clear

Marks an atlas as completely clear.
===============
*/
void Atlas_Clear(texatlas_t *atlas) {
	memset(atlas->allocated, 0, sizeof(atlas->allocated[0])*atlas->width);
}

/*
===============
Atlas_AllocBlock

Allocates a block in the texture atlas.
===============
*/
void Atlas_AllocBlock(texatlas_t *atlas, int w, int h, int *x, int *y)
{
	int		i, j;
	int		best, best2;
	int		bestx;

	best = atlas->height;

	for (i=0 ; i<atlas->width-w ; i+=(1<<EXPECTED_EXTRA_MIP_LEVELS))
	{
		best2 = 0;

		for (j=0 ; j<w ; j++)
		{
			if (atlas->allocated[i+j] >= best)
				break;
			if (atlas->allocated[i+j] > best2)
				best2 = atlas->allocated[i+j];
		}
		if (j == w)
		{	// this is a valid spot
			*x = i;
			*y = best = best2;
		}
	}

	// Expand for Y mipmap alignment
	best = (best + ((1<<EXPECTED_EXTRA_MIP_LEVELS)-1) & ~((1<<EXPECTED_EXTRA_MIP_LEVELS)-1));

	if (best + h > atlas->height)
		Sys_Error ("Atlas_AllocBlock: full");

	for (i=0 ; i<w ; i++)
		atlas->allocated[*x + i] = best + h;
}


