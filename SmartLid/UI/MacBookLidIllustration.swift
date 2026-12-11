import SwiftUI

struct MacBookLidIllustration: View {
    let selectedAngle: Double
    let physicalAngle: Double?
    let isAligned: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.085, green: 0.088, blue: 0.095)
            : Color(red: 0.945, green: 0.948, blue: 0.955)
    }

    private var cardBorder: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.08)
    }

    private var selectedDotColor: Color {
        colorScheme == .dark ? Color(white: 0.68) : Color(white: 0.42)
    }

    private var physicalDotColor: Color {
        if isAligned {
            return Color.green
        }
        return colorScheme == .dark
            ? Color(red: 0.25, green: 0.43, blue: 0.62)
            : Color(red: 0.23, green: 0.42, blue: 0.62)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(cardBorder, lineWidth: 1)
                )

            MacBookVectorCanvas(
                selectedAngle: selectedAngle,
                physicalAngle: physicalAngle,
                isAligned: isAligned,
                colorScheme: colorScheme
            )
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: selectedAngle)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: physicalAngle)

            // Top-right live angle readout
            VStack(alignment: .trailing, spacing: 2) {
                Text("Current angle")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let physicalAngle {
                    Text("\(Int(physicalAngle.rounded()))°")
                        .font(.system(size: 30, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                } else {
                    Text("Unavailable")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 14)
            .padding(.trailing, 16)

            // Bottom-center legend
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(selectedDotColor)
                        .frame(width: 7, height: 7)
                    Text("Selected angle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(physicalDotColor)
                        .frame(width: 7, height: 7)
                    Text("Physical angle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        let selectedText = "Selected cutoff angle \(Int(selectedAngle.rounded())) degrees"
        if let physicalAngle {
            let alignedText = isAligned ? ", aligned with physical lid" : ""
            return "MacBook lid illustration. \(selectedText). Current physical lid angle \(Int(physicalAngle.rounded())) degrees\(alignedText)."
        }
        return "MacBook lid illustration. \(selectedText). Physical lid angle unavailable."
    }
}

/// Animatable vector drawing so SwiftUI interpolates lid angle smoothly around the hinge pivot.
private struct MacBookVectorCanvas: View, Animatable {
    var selectedAngle: Double
    var physicalAngle: Double?
    let isAligned: Bool
    let colorScheme: ColorScheme

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(selectedAngle, physicalAngle ?? -1) }
        set {
            selectedAngle = newValue.first
            if physicalAngle != nil, newValue.second >= 0 {
                physicalAngle = newValue.second
            }
        }
    }

    var body: some View {
        Canvas { context, size in
            let hingeY = size.height * 0.77
            let maxVerticalClearance = max(80, hingeY - 22)
            let baseLength = min(size.width * 0.72, maxVerticalClearance * 1.65)
            let lidLength = min(maxVerticalClearance * 0.96, baseLength * 0.76)
            let hingeX = (size.width - baseLength) * 0.5 + 8
            let hinge = CGPoint(x: hingeX, y: hingeY)
            let baseHeight: CGFloat = 9.5
            let lidThickness: CGFloat = 10.0

            // 1. Angle measurement arc (from base to selected threshold)
            drawAngleArc(
                in: &context,
                hinge: hinge,
                radius: lidLength * 0.34,
                angleDegrees: clampAngle(selectedAngle)
            )

            // 2. Ghost lid (actual physical lid angle, translucent)
            if let physicalAngle {
                let clampedPhysical = clampAngle(physicalAngle)
                drawLid(
                    in: &context,
                    hinge: hinge,
                    length: lidLength,
                    thickness: lidThickness,
                    angleDegrees: clampedPhysical,
                    isGhost: true
                )
            }

            // 3. Primary solid lid (selected cutoff threshold)
            drawLid(
                in: &context,
                hinge: hinge,
                length: lidLength,
                thickness: lidThickness,
                angleDegrees: clampAngle(selectedAngle),
                isGhost: false
            )

            // 4. Stationary MacBook base
            drawBase(
                in: &context,
                hinge: hinge,
                length: baseLength,
                height: baseHeight
            )

            // 5. Physical hinge pivot cap
            drawHinge(in: &context, hinge: hinge, radius: 5.5)
        }
    }

    private func clampAngle(_ angle: Double) -> Double {
        min(max(angle, 0), 125)
    }

    private func drawAngleArc(
        in context: inout GraphicsContext,
        hinge: CGPoint,
        radius: CGFloat,
        angleDegrees: Double
    ) {
        guard angleDegrees > 1 else { return }

        var arcPath = Path()
        arcPath.addArc(
            center: hinge,
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(-angleDegrees),
            clockwise: true
        )

        let arcColor: Color = isAligned
            ? Color.green.opacity(0.95)
            : Color(red: 0.10, green: 0.73, blue: 0.63).opacity(0.88)

        context.stroke(
            arcPath,
            with: .color(arcColor),
            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, dash: [4.5, 4.5])
        )
    }

    private func drawLid(
        in context: inout GraphicsContext,
        hinge: CGPoint,
        length: CGFloat,
        thickness: CGFloat,
        angleDegrees: Double,
        isGhost: Bool
    ) {
        var ctx = context
        ctx.translateBy(x: hinge.x, y: hinge.y)
        ctx.rotate(by: .degrees(-angleDegrees))

        let lidRect = CGRect(x: -2, y: -thickness * 0.72, width: length, height: thickness)
        let lidPath = Path(roundedRect: lidRect, cornerRadius: thickness * 0.38)

        if isGhost {
            let fillColor: Color = isAligned
                ? Color.green.opacity(0.28)
                : (colorScheme == .dark
                    ? Color(red: 0.22, green: 0.38, blue: 0.58).opacity(0.32)
                    : Color(red: 0.20, green: 0.36, blue: 0.56).opacity(0.26))

            let strokeColor: Color = isAligned
                ? Color.green.opacity(0.75)
                : (colorScheme == .dark
                    ? Color(red: 0.34, green: 0.54, blue: 0.78).opacity(0.45)
                    : Color(red: 0.22, green: 0.40, blue: 0.62).opacity(0.42))

            ctx.fill(lidPath, with: .color(fillColor))
            ctx.stroke(lidPath, with: .color(strokeColor), lineWidth: 1.0)

            // Subtle inner screen edge on ghost lid
            let screenRect = CGRect(x: 12, y: -1.6, width: max(12, length - 22), height: 2.2)
            ctx.fill(Path(roundedRect: screenRect, cornerRadius: 1), with: .color(strokeColor.opacity(0.6)))
        } else {
            let topColor = colorScheme == .dark ? Color(white: 0.80) : Color(white: 0.74)
            let midColor = colorScheme == .dark ? Color(white: 0.64) : Color(white: 0.58)
            let bottomColor = colorScheme == .dark ? Color(white: 0.48) : Color(white: 0.44)

            let gradient = Gradient(colors: [topColor, midColor, bottomColor])
            ctx.fill(
                lidPath,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: 0, y: lidRect.minY),
                    endPoint: CGPoint(x: 0, y: lidRect.maxY)
                )
            )

            // Thin dark screen surface strip along the inner edge of the lid
            let screenRect = CGRect(x: 10, y: lidRect.maxY - 3.6, width: max(16, length - 18), height: 2.6)
            let screenColor = colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.20)
            ctx.fill(Path(roundedRect: screenRect, cornerRadius: 1.2), with: .color(screenColor))

            // Subtle outer edge specular highlight
            let highlightStroke = colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.18)
            ctx.stroke(lidPath, with: .color(highlightStroke), lineWidth: 0.75)
        }
    }

    private func drawBase(
        in context: inout GraphicsContext,
        hinge: CGPoint,
        length: CGFloat,
        height: CGFloat
    ) {
        let startX = hinge.x - 6
        let topY = hinge.y + 1.5
        let bottomY = topY + height
        let rightTopX = startX + length - 14
        let rightBottomX = startX + length

        var basePath = Path()
        basePath.move(to: CGPoint(x: startX + 4, y: topY))
        basePath.addLine(to: CGPoint(x: rightTopX, y: topY))
        basePath.addLine(to: CGPoint(x: rightBottomX, y: bottomY))
        basePath.addLine(to: CGPoint(x: startX + 3, y: bottomY))
        basePath.addQuadCurve(
            to: CGPoint(x: startX + 4, y: topY),
            control: CGPoint(x: startX - 2, y: topY + height * 0.5)
        )
        basePath.closeSubpath()

        let topSilver = colorScheme == .dark ? Color(white: 0.80) : Color(white: 0.76)
        let midSilver = colorScheme == .dark ? Color(white: 0.62) : Color(white: 0.58)
        let bottomSilver = colorScheme == .dark ? Color(white: 0.44) : Color(white: 0.42)

        context.fill(
            basePath,
            with: .linearGradient(
                Gradient(colors: [topSilver, midSilver, bottomSilver]),
                startPoint: CGPoint(x: startX, y: topY),
                endPoint: CGPoint(x: startX, y: bottomY)
            )
        )

        let border = colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.18)
        context.stroke(basePath, with: .color(border), lineWidth: 0.75)
    }

    private func drawHinge(in context: inout GraphicsContext, hinge: CGPoint, radius: CGFloat) {
        let rect = CGRect(
            x: hinge.x - radius,
            y: hinge.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        let circle = Path(ellipseIn: rect)

        let gradient = Gradient(colors: [
            colorScheme == .dark ? Color(white: 0.74) : Color(white: 0.70),
            colorScheme == .dark ? Color(white: 0.46) : Color(white: 0.45)
        ])
        context.fill(
            circle,
            with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            )
        )
        context.stroke(
            circle,
            with: .color(colorScheme == .dark ? Color.white.opacity(0.25) : Color.black.opacity(0.22)),
            lineWidth: 0.8
        )
    }
}
