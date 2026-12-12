import Foundation

/// The constant-velocity Kalman filter ByteTrack uses for each player box,
/// with state (center x, center y, aspect ratio w/h, height) plus a
/// velocity for each.
///
/// ByteTrack's matrices treat the four coordinates independently (the
/// motion and measurement matrices are block-diagonal and every noise
/// matrix is diagonal), so the 8x8 filter splits exactly into four 2x2
/// filters, one per coordinate. That is what this does; the noise values
/// are ByteTrack's (`std_weight_position = 1/20`, `std_weight_velocity =
/// 1/160`, scaled by box height). Source: ByteTrack
/// yolox/tracker/kalman_filter.py (MIT license).
struct KalmanBoxFilter: Hashable, Sendable {
    struct Axis: Hashable, Sendable {
        var position: Double
        var velocity: Double
        var p00: Double
        var p01: Double
        var p11: Double

        mutating func predict(positionNoise q0: Double, velocityNoise q1: Double) {
            position += velocity
            p00 = p00 + 2 * p01 + p11 + q0
            p01 = p01 + p11
            p11 = p11 + q1
        }

        mutating func update(measurement z: Double, noise r: Double) {
            let s = p00 + r
            let k0 = p00 / s
            let k1 = p01 / s
            let innovation = z - position
            position += k0 * innovation
            velocity += k1 * innovation
            let new00 = (1 - k0) * p00
            let new01 = (1 - k0) * p01
            let new11 = p11 - k1 * p01
            p00 = new00
            p01 = new01
            p11 = new11
        }
    }

    static let weightPosition = 1.0 / 20.0
    static let weightVelocity = 1.0 / 160.0

    var cx: Axis
    var cy: Axis
    var aspect: Axis
    var height: Axis

    init(box: BoxRect) {
        let h = box.height
        let wp = Self.weightPosition, wv = Self.weightVelocity
        func axis(_ value: Double, _ posStd: Double, _ velStd: Double) -> Axis {
            Axis(position: value, velocity: 0, p00: posStd * posStd, p01: 0, p11: velStd * velStd)
        }
        cx = axis(box.centerX, 2 * wp * h, 10 * wv * h)
        cy = axis(box.centerY, 2 * wp * h, 10 * wv * h)
        aspect = axis(box.width / max(box.height, 1e-6), 1e-2, 1e-5)
        height = axis(h, 2 * wp * h, 10 * wv * h)
    }

    var box: BoxRect {
        let h = height.position
        return BoxRect(centerX: cx.position, centerY: cy.position, width: aspect.position * h, height: h)
    }

    mutating func predict() {
        let h = height.position
        let qp = (Self.weightPosition * h) * (Self.weightPosition * h)
        let qv = (Self.weightVelocity * h) * (Self.weightVelocity * h)
        cx.predict(positionNoise: qp, velocityNoise: qv)
        cy.predict(positionNoise: qp, velocityNoise: qv)
        aspect.predict(positionNoise: 1e-4, velocityNoise: 1e-10)
        height.predict(positionNoise: qp, velocityNoise: qv)
    }

    mutating func update(with box: BoxRect) {
        let h = height.position
        let r = (Self.weightPosition * h) * (Self.weightPosition * h)
        cx.update(measurement: box.centerX, noise: r)
        cy.update(measurement: box.centerY, noise: r)
        aspect.update(measurement: box.width / max(box.height, 1e-6), noise: 1e-2)
        height.update(measurement: box.height, noise: r)
    }

    /// Moves the filter with the camera (BoT-SORT's camera motion
    /// compensation): position follows the pan and zoom, velocity and box
    /// size scale with the zoom, and the uncertainties scale with them.
    /// The aspect ratio is unchanged by a zoom.
    mutating func apply(_ m: CameraMotion) {
        let s = m.scale
        func scaleAxis(_ a: inout Axis) {
            a.position *= s
            a.velocity *= s
            a.p00 *= s * s
            a.p01 *= s * s
            a.p11 *= s * s
        }
        scaleAxis(&cx)
        scaleAxis(&cy)
        scaleAxis(&height)
        cx.position += m.tx
        cy.position += m.ty
    }

    /// ByteTrack zeroes the height velocity of tracks that are not
    /// currently matched before predicting them.
    mutating func stopHeightChange() { height.velocity = 0 }
}
