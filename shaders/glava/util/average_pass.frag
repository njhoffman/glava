out vec4 fragment;
in vec4 gl_FragCoord;

#include ":util/common.glsl"

/*
  This averaging shader uses compile-time loop generation to ensure two things:
  
  - We can avoid requiring GL 4.3 features to dynamically index texture arrays
  - We ensure no branching occurs in this shader for optimial performance.
  
  The alternative is requiring the GLSL compiler to determine that a loop for
  texture array indexes (which must be determined at compile-time in 3.3) can be
  expanded if the bounds are constant. This is somewhat vendor-specific so GLava
  provides a special `#expand` macro to solve this problem in the preprocessing
  stage.
*/

#define SAMPLER(I) uniform sampler1D t##I;
#expand SAMPLER _AVG_FRAMES

/* The weight of frame I, newest first. The first & last frames weigh less, except for two frames, which have no
   middle; three get a 'shallow' window, so that the outer ones count at all */
#if _AVG_WINDOW == 0 || _AVG_FRAMES < 3
#define WEIGHT(I) 1.0
#elif _AVG_FRAMES == 3
#define WEIGHT(I) window_shallow(I, 2)
#else
#define WEIGHT(I) window(I, _AVG_FRAMES - 1)
#endif

/* The height every setting gives, whatever the number of frames and the window: the mean of window(), which modules'
   AMPLIFY values are made for. transform_average (render.c) is the same average on the CPU */
#define AVG_GAIN 0.53836

void main() {
    float r = 0.0, weights = 0.0;
    
    #define F(I) r += WEIGHT(I) * texelFetch(t##I, int(gl_FragCoord.x), 0).r; weights += WEIGHT(I)
    #expand F _AVG_FRAMES
    
    fragment.r = AVG_GAIN * r / weights;
}
