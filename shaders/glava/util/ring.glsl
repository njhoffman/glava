/* The circular modules (radial, circle, halo) lay the spectrum round a ring: the low end at the angle -ROTATE, the
   left channel one way round from it and the right the other, up to the high end opposite.
   ring_index(theta, rotate) is a screen angle's place on that layout, -PI to PI: its sign is the channel (positive
   the left, before a module's own flip) and its size over PI the place on the spectrum, low to high. Any angle
   works: atan's -PI to PI, or a particle's 0 past 2 PI. */

float ring_index(float theta, float rotate) {
    return mod(theta + rotate + 3.14159265359, 6.28318530718) - 3.14159265359;
}
