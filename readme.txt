This contains a modified version of Quake 1, and an external renderer written in Zig with an API written in C.
The Zig version used here is 0.17.1.
It runs on Linux. It probably doesn't even run on any of the BSDs at the moment (mostly due to using inotify). There's no fucking way it runs on Windows right now. I'll work that out once I get closer to actually needing to get Windows users involved in working on the renderer, in which case it will be on a different repository without any of the Quake 1 stuff.

WinQuake/ contains all the code. Stuff directly in this directory is modified Quake 1 code, and licensed under the GPL version 2.0 or later. See gnu.txt for the licence.

WinQuake/extrend/ contains the external renderer. Everything here is licensed under the 0-clause BSD licence. See WinQuake/extrend/0bsd.txt for the licence. Or don't, because it's a public domain declaration with no warranty express or implied, and now you know everything you need to know. I picked it because it was one of the shortest public domain declarations I could use.

Fundamentally, the extrend code is based on what is possible in OpenGL ES. Originally I targeted ES 2.0 because it's 324 pages worth of specification, but after encountering a few too many weird things (e.g. FBO framebuffers are 16 bits per pixel) I decided to bite the bullet and add an extra 200 pages of reading, so now you're stuck with ES 3.0 and its 524 pages of bedtime reading.

Or in WebGL terms, your browser needs WebGL 2, as WebGL 1 won't cut it.

There's a bunch of other stuff I could write here, but I just need a readme with the licensing information in it so I can push this repository somewhere. Also the odds of this being used as part of vibeslop are pretty high (it's for a group who tends to vibecode) so that's why I've put it on SlopHub and not Codeberg. But this *is* 99.9% AI-free.

...I did consult a local LLM for the answer to a differential equation, but threw it out because it was completely fucking wrong and so I went with a closer estimate instead. But that *is* a rough estimate so the explosion particle effect, if left to exist long enough, will result in the particles contracting inwards a bit.

It's one of those things that I sometimes get tempted by, then give in, and then end up disappointed and go back to not using it.
