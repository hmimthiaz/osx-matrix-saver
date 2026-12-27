// Stands in for the parts of Apple's simd module that the shared code uses, as Linux has no such module.
import Foundation

public func simd_length<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint {
    (v * v).sum().squareRoot()
}

public func simd_normalize<V: SIMD>(_ v: V) -> V where V.Scalar: FloatingPoint {
    v / simd_length(v)
}

// A rotation.
public struct simd_quatd {
    let imaginary: SIMD3<Double>
    let real: Double

    init(imaginary: SIMD3<Double>, real: Double) {
        self.imaginary = imaginary
        self.real = real
    }

    // The axis must have a length of 1.
    public init(angle: Double, axis: SIMD3<Double>) {
        self.init(imaginary: axis * sin(angle / 2), real: cos(angle / 2))
    }

    public var inverse: simd_quatd {
        let size = (imaginary * imaginary).sum() + real * real
        return simd_quatd(imaginary: -imaginary / size, real: real / size)
    }

    // Turns by the right-hand rotation first.
    public static func * (a: simd_quatd, b: simd_quatd) -> simd_quatd {
        simd_quatd(imaginary: a.real * b.imaginary + b.real * a.imaginary + cross(a.imaginary, b.imaginary),
                   real: a.real * b.real - (a.imaginary * b.imaginary).sum())
    }

    // The rotation must have a length of 1.
    public func act(_ v: SIMD3<Double>) -> SIMD3<Double> {
        let twice = 2 * cross(imaginary, v)
        return v + real * twice + cross(imaginary, twice)
    }
}

private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
