// What the user can change. The shared flight code reads the two speeds.
struct Settings {
    var flySpeed = 1.0
    var rainSpeed = 1.0
    var cellWidth = 14.0                               // character width in points at a middle distance
    var trail = SIMD3<Float>(0.10, 1.00, 0.35)          // the same green as the Mac version
    var accent = SIMD3<Float>(1.00, 0.62, 0.20)        // amber, for a few columns
    var backdrop = SIMD3<Float>(0.000, 0.008, 0.004)   // nearly black
}
