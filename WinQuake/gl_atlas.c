// Texture atlas management.

#include "quakedef.h"

/*
===============
Atlas_Init

Creates a texture atlas to fill with subtextures.
===============
*/
void Atlas_Init(texatlas_t *atlas, unsigned int width, unsigned int height, unsigned int extramips) {
	GLint savedtex;

	if (atlas->gltex != 0) {
		glDeleteTextures(1, &(atlas->gltex));
		atlas->gltex = 0;
		free(atlas->allocated);
		atlas->allocated = NULL;
	}
	memset(atlas, 0, sizeof(*atlas));
	atlas->width = width;
	atlas->height = height;
	atlas->extramips = extramips;
	glGenTextures(1, &(atlas->gltex));
	atlas->allocated = malloc(sizeof(atlas->allocated[0])*atlas->width);
	memset(atlas->allocated, 0, sizeof(atlas->allocated[0])*atlas->width);

	glGetIntegerv(GL_TEXTURE_BINDING_2D, &savedtex);
	glBindTexture(GL_TEXTURE_2D, atlas->gltex);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
	glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAX_LEVEL, atlas->extramips);
	glTexImage2D (GL_TEXTURE_2D, 0, GL_RGBA, atlas->width, atlas->height, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
	glBindTexture(GL_TEXTURE_2D, savedtex);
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

	for (i=0 ; i<atlas->width-w ; i+=(1<<atlas->extramips))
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
	best = (best + ((1<<atlas->extramips)-1) & ~((1<<atlas->extramips)-1));

	if (best + h > atlas->height)
		Sys_Error ("Atlas_AllocBlock: full");

	for (i=0 ; i<w ; i++)
		atlas->allocated[*x + i] = best + h;

	atlas->needs_remip = true;
}

/*
===============
Atlas_Remip

Regenerates mipmaps if needed.
===============
*/
void Atlas_Remip(texatlas_t *atlas)
{
	glBindTexture(GL_TEXTURE_2D, atlas->gltex);
	glGenerateMipmap(GL_TEXTURE_2D);
	glBindTexture(GL_TEXTURE_2D, 0);
}
