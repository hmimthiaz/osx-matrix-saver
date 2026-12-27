// What the user can change. The shared flight code reads the two speeds.
struct Settings {
    var flySpeed = 1.0
    var rainSpeed = 1.0
    var greetsByName = false                           // the message can appear on a locked screen, so people opt in
    var cellWidth = 14.0                               // character width in points at a middle distance
    var trail = SIMD3<Float>(0.10, 1.00, 0.352)         // the Mac version's hue of 0.38 and saturation of 0.9
}
