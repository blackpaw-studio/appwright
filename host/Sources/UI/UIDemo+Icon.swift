import AgentKit
import EditRunKit
import UIKit

/// Image icons for the screenshot scenes, as flags beside `-ui-demo <scene>`:
/// `-image-icon` gives the first app (in the project list, Hello World) an `AppIcon.png`; `-icon-pick crop|small` opens the Edit Icon sheet with a picture
/// just chosen, a wide one or one too small for an icon.
extension UIDemo {
    var editIconPick: Data? {
        switch DebugLaunch.value(after: "-icon-pick") {
        case "crop": Self.landscape(CGSize(width: 2_400, height: 1_600)).jpegData(compressionQuality: 0.9)
        case "small": Self.landscape(CGSize(width: 180, height: 180)).pngData()
        default: nil
        }
    }

    @MainActor
    static func seedIconImage(store: ProjectStore, projectID: UUID) {
        guard DebugLaunch.contains("-image-icon"),
              let png = landscape(CGSize(width: 1_024, height: 1_024)).pngData() else { return }
        try? store.writeRootFile(.appIcon, png, in: projectID)
    }

    /// A sunset over hills, drawn to fill `size`: clearly a picture, not a symbol on a tint.
    private static func landscape(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext, (w, h) = (size.width, size.height)
            let sky = CGGradient(colorsSpace: nil, colors: [UIColor(red: 0.16, green: 0.12, blue: 0.42, alpha: 1).cgColor,
                                                            UIColor(red: 0.95, green: 0.42, blue: 0.42, alpha: 1).cgColor,
                                                            UIColor(red: 1, green: 0.80, blue: 0.45, alpha: 1).cgColor] as CFArray,
                                 locations: [0, 0.6, 1])!
            cg.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: h * 0.8), options: .drawsAfterEndLocation)
            UIColor(red: 1, green: 0.95, blue: 0.8, alpha: 1).setFill()
            let sun = h * 0.26
            cg.fillEllipse(in: CGRect(x: w / 2 - sun / 2, y: h * 0.36, width: sun, height: sun))
            for (color, top, phase) in [(UIColor(red: 0.42, green: 0.22, blue: 0.46, alpha: 1), 0.62, 0.0),
                                        (UIColor(red: 0.20, green: 0.12, blue: 0.32, alpha: 1), 0.76, 2.2)] {
                color.setFill()
                let hill = UIBezierPath()
                hill.move(to: CGPoint(x: 0, y: h))
                for step in 0...60 {
                    let x = w * CGFloat(step) / 60
                    hill.addLine(to: CGPoint(x: x, y: h * (top + 0.07 * sin(x / h * 4.5 + phase))))
                }
                hill.addLine(to: CGPoint(x: w, y: h))
                hill.fill()
            }
        }
    }
}
