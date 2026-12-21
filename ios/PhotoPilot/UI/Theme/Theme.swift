import UIKit

enum ThemeColor {
    static let canvas = dynamic(light: 0xF4F1EB, dark: 0x171A18)
    static let panel = dynamic(light: 0xFCFAF6, dark: 0x242825)
    static let textPrimary = dynamic(light: 0x202321, dark: 0xF4F1EB)
    static let textSecondary = dynamic(light: 0x62675F, dark: 0xB7BDB4)
    static let accentBrand = dynamic(light: 0xB89A68, dark: 0xCFB380)
    static let accentAction = dynamic(light: 0x6A5431, dark: 0xDBC69F)
    static let separator = dynamic(light: 0xDDDCD4, dark: 0x3D443F)
    static let statusSuccess = dynamic(light: 0x35644A, dark: 0x91BC9F)
    static let statusWarning = dynamic(light: 0x865B20, dark: 0xE0BC7B)
    static let statusError = dynamic(light: 0xA73930, dark: 0xEEAAA2)
    static let restSurface = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let restCard = UIColor(red: 0x21 / 255, green: 0x24 / 255, blue: 0x22 / 255, alpha: 1)
    static let textOnPhoto = UIColor(red: 0xF4 / 255, green: 0xF1 / 255, blue: 0xEB / 255, alpha: 1)
    static let photoControl = UIColor(red: 0x17 / 255, green: 0x1A / 255, blue: 0x18 / 255, alpha: 1)

    static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

enum ThemeFont {
    static func title() -> UIFont { scaled(size: 32, weight: .semibold, textStyle: .largeTitle) }
    static func heading() -> UIFont { scaled(size: 22, weight: .semibold, textStyle: .title2) }
    static func body() -> UIFont { scaled(size: 17, weight: .regular, textStyle: .body) }
    static func caption() -> UIFont { scaled(size: 15, weight: .regular, textStyle: .subheadline) }
    static func meta() -> UIFont { scaled(size: 13, weight: .regular, textStyle: .footnote) }

    static func clock() -> UIFont {
        let base = UIFont.monospacedDigitSystemFont(ofSize: 64, weight: .medium)
        return UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: base, maximumPointSize: 88)
    }

    private static func scaled(size: CGFloat, weight: UIFont.Weight, textStyle: UIFont.TextStyle) -> UIFont {
        UIFontMetrics(forTextStyle: textStyle).scaledFont(for: UIFont.systemFont(ofSize: size, weight: weight))
    }
}

enum WeatherIcon {
    static func symbolName(for conditionCode: String) -> String {
        switch conditionCode {
        case "clear": return "sun.max.fill"
        case "partly_cloudy": return "cloud.sun.fill"
        case "cloudy": return "cloud.fill"
        case "fog": return "cloud.fog.fill"
        case "drizzle": return "cloud.drizzle.fill"
        case "rain": return "cloud.rain.fill"
        case "heavy_rain": return "cloud.heavyrain.fill"
        case "snow", "heavy_snow": return "cloud.snow.fill"
        case "thunderstorm": return "cloud.bolt.rain.fill"
        case "hail": return "cloud.hail.fill"
        case "windy": return "wind"
        case "haze": return "sun.haze.fill"
        case "sand": return "sun.dust.fill"
        default: return "cloud.fill"
        }
    }
}

enum ThemeMetrics {
    static let space4: CGFloat = 4
    static let space8: CGFloat = 8
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space24: CGFloat = 24
    static let space32: CGFloat = 32
    static let space48: CGFloat = 48
    static let radiusThumbnail: CGFloat = 12
    static let radiusGroup: CGFloat = 16
    static let radiusModal: CGFloat = 24
    static let sidebarWidth: CGFloat = 216
    static let railWidth: CGFloat = 88
    static let contentInset: CGFloat = 32
    static let contentInsetCompact: CGFloat = 16
    static let bodyMaxWidth: CGFloat = 720
    static let gridGap: CGFloat = 16
    static let gridCellMin: CGFloat = 150
    static let gridCellMinCompact: CGFloat = 85
    static let gridCellMax: CGFloat = 240
    static let touchTarget: CGFloat = 44
    static let controlOpacity: CGFloat = 0.94
}

@MainActor
final class GlassSurfaceView: UIVisualEffectView {
    private let onPhoto: Bool

    init(onPhoto: Bool = false) {
        self.onPhoto = onPhoto
        super.init(effect: nil)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        updateMaterial()
        NotificationCenter.default.addObserver(self, selector: #selector(materialEnvironmentChanged), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(materialEnvironmentChanged), name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(materialEnvironmentChanged), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc nonisolated private func materialEnvironmentChanged() {
        Task { @MainActor [weak self] in self?.updateMaterial() }
    }

    private func updateMaterial() {
        let process = ProcessInfo.processInfo
        let solid = UIAccessibility.isReduceTransparencyEnabled || process.isLowPowerModeEnabled ||
            process.thermalState == .serious || process.thermalState == .critical
        if solid {
            effect = nil
            backgroundColor = onPhoto ? ThemeColor.photoControl : ThemeColor.panel
        } else if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = onPhoto ? ThemeColor.photoControl.withAlphaComponent(0.72) : ThemeColor.panel.withAlphaComponent(0.35)
            effect = glass
            backgroundColor = .clear
        } else if onPhoto {
            effect = nil
            backgroundColor = ThemeColor.photoControl.withAlphaComponent(0.9)
        } else {
            effect = UIBlurEffect(style: .systemChromeMaterial)
            backgroundColor = .clear
        }
    }

    static func install(in host: UIView, onPhoto: Bool = false) {
        let surface = GlassSurfaceView(onPhoto: onPhoto)
        surface.frame = host.bounds
        host.backgroundColor = .clear
        host.insertSubview(surface, at: 0)
        host.clipsToBounds = true
    }
}

@MainActor
extension UIViewController {
    func updateFoldFormSafeArea() {
        guard #available(iOS 27.1, *) else { return }
        let current = additionalSafeAreaInsets
        let actual = view.safeAreaInsets
        let safe = view.bounds.inset(by: UIEdgeInsets(
            top: max(0, actual.top - current.top),
            left: max(0, actual.left - current.left),
            bottom: max(0, actual.bottom - current.bottom),
            right: max(0, actual.right - current.right)
        ))
        var next = UIEdgeInsets.zero
        for region in view.reservedRegions(kind: .division) where region.isActive {
            let fold = region.frame
            if fold.height >= safe.height * 0.5, fold.minX > safe.minX, fold.maxX < safe.maxX {
                if fold.minX - safe.minX >= safe.maxX - fold.maxX {
                    next.right = safe.maxX - fold.minX
                } else {
                    next.left = fold.maxX - safe.minX
                }
                break
            }
            if fold.width >= safe.width * 0.5, fold.minY > safe.minY, fold.maxY < safe.maxY {
                if fold.minY - safe.minY >= safe.maxY - fold.maxY {
                    next.bottom = safe.maxY - fold.minY
                } else {
                    next.top = fold.maxY - safe.minY
                }
                break
            }
        }
        if current != next { additionalSafeAreaInsets = next }
    }
}
