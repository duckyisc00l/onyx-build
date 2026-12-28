import UIKit

/// Files from the player's Minecraft Java jar that the title screen uses.
/// All of them are read from the player's own import at runtime; none ship with Onyx.
enum GUIFiles {
    static let wanted: [String: String] = [
        "assets/minecraft/textures/gui/title/minecraft.png": "logo.png",
        "assets/minecraft/textures/font/ascii.png": "ascii.png",
        "assets/minecraft/textures/gui/sprites/widget/button.png": "button.png",
        "assets/minecraft/textures/gui/sprites/widget/button_highlighted.png": "button_highlighted.png",
        "assets/minecraft/textures/gui/sprites/widget/button_disabled.png": "button_disabled.png",
        "assets/minecraft/textures/gui/widgets.png": "widgets.png",
        "assets/minecraft/textures/gui/title/background/panorama_0.png": "panorama_0.png",
        "assets/minecraft/textures/gui/title/background/panorama_1.png": "panorama_1.png",
        "assets/minecraft/textures/gui/title/background/panorama_2.png": "panorama_2.png",
        "assets/minecraft/textures/gui/title/background/panorama_3.png": "panorama_3.png",
        "assets/minecraft/texts/splashes.txt": "splashes.txt",
    ]

    static var dir: URL {
        let d = TexturePack.importedDir.appendingPathComponent("gui", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func image(_ name: String) -> CGImage? {
        UIImage(contentsOfFile: dir.appendingPathComponent(name).path)?.cgImage
    }
}

/// Draws text with the jar's own bitmap font (ascii.png), Java-style, with a drop shadow.
final class BitmapFont {
    private let sheet: CGImage
    private let cell: Int
    private var widths = [Int](repeating: 6, count: 256)

    init?() {
        guard let img = GUIFiles.image("ascii.png") else { return nil }
        sheet = img
        cell = img.width / 16
        // Each glyph's width is its rightmost lit column.
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        for code in 0..<256 {
            let cx = (code % 16) * cell, cy = (code / 16) * cell
            var right = -1
            for x in 0..<cell { for y in 0..<cell where px[((cy + y) * w + cx + x) * 4 + 3] > 0 { right = max(right, x) } }
            widths[code] = right < 0 ? 0 : right + 1
        }
        widths[32] = cell / 2   // space
    }

    private var px8: Int { cell / 8 }

    /// Advance width of one character, in font pixels (cell units).
    private func advance(_ c: Int) -> Int { widths[c] + px8 }

    private func codes(_ s: String) -> [Int] {
        s.unicodeScalars.map { $0.value < 256 && $0.value >= 32 ? Int($0.value) : 63 }
    }

    /// Text width in GUI texels.
    func width(_ s: String) -> CGFloat {
        CGFloat(codes(s).reduce(0) { $0 + advance($1) }) / CGFloat(px8)
    }

    /// Returns an image whose point size is in GUI texels (8 tall, plus the shadow).
    func render(_ s: String, color: UIColor, shadow: Bool = true, outline: UIColor? = nil) -> UIImage {
        let cs = codes(s)
        let pad = outline != nil ? px8 : 0
        let wPx = max(1, cs.reduce(0) { $0 + advance($1) } + px8 + pad * 2)
        let hPx = cell + px8 + pad * 2
        let layer = { (c: UIColor) -> CGImage in
            let ctx = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: wPx * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .none
            var x = 0
            for code in cs {
                if let g = self.sheet.cropping(to: CGRect(x: (code % 16) * self.cell, y: (code / 16) * self.cell, width: self.cell, height: self.cell)) {
                    ctx.draw(g, in: CGRect(x: x, y: hPx - self.cell, width: self.cell, height: self.cell))
                }
                x += self.advance(code)
            }
            ctx.setBlendMode(.sourceAtop)
            ctx.setFillColor(c.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: wPx, height: hPx))
            return ctx.makeImage()!
        }
        let out = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: wPx * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        out.interpolationQuality = .none
        if let o = outline {
            let ol = layer(o)
            for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                out.draw(ol, in: CGRect(x: pad + dx * px8, y: -pad + dy * px8, width: wPx, height: hPx))
            } }
            out.draw(layer(color), in: CGRect(x: pad, y: -pad, width: wPx, height: hPx))
        } else {
            if shadow {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                color.getRed(&r, green: &g, blue: &b, alpha: &a)
                out.draw(layer(UIColor(red: r / 4, green: g / 4, blue: b / 4, alpha: a)),
                         in: CGRect(x: px8, y: -px8, width: wPx, height: hPx))
            }
            out.draw(layer(color), in: CGRect(x: 0, y: 0, width: wPx, height: hPx))
        }
        return UIImage(cgImage: out.makeImage()!, scale: CGFloat(px8), orientation: .up)
    }
}

/// A Java-style menu button using the jar's own button textures.
final class MenuButton: UIControl {
    private let bg = UIImageView()
    private let label = UIImageView()
    private let normalImg: UIImage?, hiImg: UIImage?, offImg: UIImage?
    private let fallbackText = UILabel()

    init(title: String, font: BitmapFont?, enabled: Bool = true) {
        let tex = MenuButton.textures()
        normalImg = tex.0; hiImg = tex.1; offImg = tex.2
        super.init(frame: .zero)
        isEnabled = enabled
        for v in [bg, label] {
            v.layer.magnificationFilter = .nearest
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        bg.image = enabled ? normalImg : offImg
        if normalImg == nil {
            bg.backgroundColor = UIColor(white: 0.42, alpha: 1)
            bg.layer.borderColor = UIColor.black.cgColor
            bg.layer.borderWidth = 2
        }
        if let f = font {
            label.image = f.render(title, color: enabled ? .white : UIColor(white: 0.63, alpha: 1))
        } else {
            fallbackText.text = title
            fallbackText.textColor = enabled ? .white : .lightGray
            fallbackText.textAlignment = .center
            fallbackText.font = .boldSystemFont(ofSize: 15)
            addSubview(fallbackText)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// (normal, highlighted, disabled), from 1.20.2+ sprites or the older widgets.png sheet.
    private static func textures() -> (UIImage?, UIImage?, UIImage?) {
        if let n = GUIFiles.image("button.png") {
            return (UIImage(cgImage: n), GUIFiles.image("button_highlighted.png").map { UIImage(cgImage: $0) },
                    GUIFiles.image("button_disabled.png").map { UIImage(cgImage: $0) })
        }
        guard let w = GUIFiles.image("widgets.png") else { return (nil, nil, nil) }
        let k = CGFloat(w.width) / 256
        func crop(_ y: CGFloat) -> UIImage? {
            w.cropping(to: CGRect(x: 0, y: y * k, width: 200 * k, height: 20 * k)).map { UIImage(cgImage: $0) }
        }
        return (crop(66), crop(86), crop(46))
    }

    /// GUI scale: points per texel.
    var guiScale: CGFloat = 2 { didSet { setNeedsLayout() } }

    override func layoutSubviews() {
        super.layoutSubviews()
        bg.frame = bounds
        if let img = label.image {
            let w = img.size.width * guiScale, h = img.size.height * guiScale
            label.frame = CGRect(x: (bounds.width - w) / 2 + guiScale / 2, y: (bounds.height - h) / 2 + guiScale, width: w, height: h)
        }
        fallbackText.frame = bounds
    }

    override var isHighlighted: Bool {
        didSet { if isEnabled { bg.image = isHighlighted ? (hiImg ?? normalImg) : normalImg } }
    }
}

/// The title screen: panorama, the player's own Minecraft logo, "SWIFT EDITION", a splash, buttons.
final class TitleView: UIView {
    var onPlay: (() -> Void)?
    var onOptions: (() -> Void)?
    var onChangeFiles: (() -> Void)?

    private let panorama = UIView()
    private var panoramaStrips: [UIImageView] = []
    private let shade = UIView()
    private let logo = UIImageView()
    private let edition = UIImageView()
    private let splash = UIImageView()
    private let versionLabel = UIImageView()
    private let notAffiliated = UIImageView()
    private var buttons: [MenuButton] = []
    private let font = BitmapFont()
    private var logoTexels = CGSize(width: 256, height: 44)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        addSubview(panorama)
        shade.backgroundColor = UIColor(white: 0, alpha: 0.12)
        addSubview(shade)
        buildPanorama()

        for v in [logo, edition, splash, versionLabel, notAffiliated] {
            v.layer.magnificationFilter = .nearest
            addSubview(v)
        }
        logo.image = TitleView.buildLogo(&logoTexels)
        if let f = font {
            edition.image = f.render("SWIFT EDITION", color: UIColor(white: 0.93, alpha: 1), outline: .black)
            splash.image = f.render(TitleView.pickSplash(), color: UIColor(red: 1, green: 1, blue: 0, alpha: 1))
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
            versionLabel.image = f.render("Onyx \(v) (Swifted)", color: .white)
            notAffiliated.image = f.render("Not affiliated with Mojang or Microsoft", color: .white)
        }

        let play = MenuButton(title: "Singleplayer", font: font)
        let multi = MenuButton(title: "Multiplayer", font: font, enabled: false)
        let options = MenuButton(title: "Options...", font: font)
        let files = MenuButton(title: "Minecraft Files", font: font)
        play.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        options.addTarget(self, action: #selector(optionsTapped), for: .touchUpInside)
        files.addTarget(self, action: #selector(filesTapped), for: .touchUpInside)
        buttons = [play, multi, options, files]
        buttons.forEach { addSubview($0) }

        // Java's splash gently pulses.
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1.0; pulse.toValue = 0.92
        pulse.duration = 0.5; pulse.autoreverses = true; pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        splash.layer.add(pulse, forKey: "pulse")
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func playTapped() { onPlay?() }
    @objc private func optionsTapped() { onOptions?() }
    @objc private func filesTapped() { onChangeFiles?() }

    private static func buildLogo(_ texels: inout CGSize) -> UIImage? {
        guard let img = GUIFiles.image("logo.png") else { return nil }
        let k = CGFloat(img.width) / 256
        if img.height == img.width {
            // Pre-1.20 layout: the logo is split into two halves on a square sheet.
            guard let a = img.cropping(to: CGRect(x: 0, y: 0, width: 155 * k, height: 44 * k)),
                  let b = img.cropping(to: CGRect(x: 0, y: 45 * k, width: 155 * k, height: 44 * k)) else { return nil }
            let w = Int(310 * k), h = Int(44 * k)
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(a, in: CGRect(x: 0, y: 0, width: 155 * k, height: 44 * k))
            ctx.draw(b, in: CGRect(x: 155 * k, y: 0, width: 155 * k, height: 44 * k))
            texels = CGSize(width: 310, height: 44)
            return ctx.makeImage().map { UIImage(cgImage: $0) }
        }
        texels = CGSize(width: 256, height: 44)
        return img.cropping(to: CGRect(x: 0, y: 0, width: 256 * k, height: 44 * k)).map { UIImage(cgImage: $0) }
    }

    private static func pickSplash() -> String {
        let ours = ["Now in Swift!", "Swift Edition!", "Powered by Metal!", "Made on an iPhone!", "Swifted!"]
        let text = (try? String(contentsOf: GUIFiles.dir.appendingPathComponent("splashes.txt"), encoding: .utf8)) ?? ""
        let java = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty && $0.count < 40 }
        if java.isEmpty || Int.random(in: 0..<4) == 0 { return ours.randomElement()! }
        return java.randomElement()!
    }

    /// Faces 0-3 of the jar's panorama, side by side, slowly panning (twice, for a seamless loop).
    private func buildPanorama() {
        let faces = (0..<4).compactMap { GUIFiles.image("panorama_\($0).png") }
        guard faces.count == 4 else {
            panorama.backgroundColor = UIColor(red: 0.3, green: 0.45, blue: 0.7, alpha: 1)
            return
        }
        for _ in 0..<2 {
            for f in faces {
                let v = UIImageView(image: UIImage(cgImage: f))
                v.contentMode = .scaleAspectFill
                v.clipsToBounds = true
                panorama.addSubview(v)
                panoramaStrips.append(v)
            }
        }
    }

    private var panning = false

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        // Java lays the menu out in GUI texels; pick a scale that fits a landscape phone.
        let s = max(1, min(h / 240, w / 400))
        let W = w / s, H = h / s

        // Panorama strip: each face is a square as tall as the screen.
        let face = max(h, w / 2)
        for (i, v) in panoramaStrips.enumerated() { v.frame = CGRect(x: CGFloat(i) * face, y: (h - face) / 2, width: face, height: face) }
        if !panoramaStrips.isEmpty && !panning {
            panning = true
            panorama.frame = CGRect(x: 0, y: 0, width: face * 8, height: h)
            UIView.animate(withDuration: 160, delay: 0, options: [.curveLinear, .repeat]) {
                self.panorama.frame.origin.x = -face * 4
            }
        } else if panoramaStrips.isEmpty {
            panorama.frame = bounds
        }
        shade.frame = bounds

        let logoW = logoTexels.width, logoTop: CGFloat = max(14, H / 4 - 46)
        logo.frame = CGRect(x: (W - logoW) / 2 * s, y: logoTop * s, width: logoW * s, height: logoTexels.height * s)
        if let e = edition.image {
            let k = min(1.7, 128 / e.size.width * 1.25)
            let ew = e.size.width * k, eh = e.size.height * k
            edition.frame = CGRect(x: (W - ew) / 2 * s, y: (logoTop + logoTexels.height - 6) * s, width: ew * s, height: eh * s)
        }
        if let sp = splash.image {
            let k = min(1.8, 100 / (sp.size.width + 32) * 1.8)
            splash.transform = .identity
            splash.bounds = CGRect(x: 0, y: 0, width: sp.size.width * k * s, height: sp.size.height * k * s)
            splash.center = CGPoint(x: (W / 2 + logoW / 2 - 38) * s, y: (logoTop + 38) * s)
            splash.transform = CGAffineTransform(rotationAngle: -20 * .pi / 180)
        }

        let y0 = max(logoTop + logoTexels.height + 20, H / 4 + 40)
        let rows: [(MenuButton, CGRect)] = [
            (buttons[0], CGRect(x: W / 2 - 100, y: y0, width: 200, height: 20)),
            (buttons[1], CGRect(x: W / 2 - 100, y: y0 + 24, width: 200, height: 20)),
            (buttons[2], CGRect(x: W / 2 - 100, y: y0 + 60, width: 98, height: 20)),
            (buttons[3], CGRect(x: W / 2 + 2, y: y0 + 60, width: 98, height: 20)),
        ]
        for (b, r) in rows {
            b.frame = CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s)
            b.guiScale = s
        }

        let safe = safeAreaInsets
        if let v = versionLabel.image {
            versionLabel.frame = CGRect(x: max(2 * s, safe.left), y: h - (v.size.height + 2) * s - safe.bottom / 2,
                                        width: v.size.width * s, height: v.size.height * s)
        }
        if let n = notAffiliated.image {
            notAffiliated.frame = CGRect(x: w - max(2 * s, safe.right) - n.size.width * s, y: h - (n.size.height + 2) * s - safe.bottom / 2,
                                         width: n.size.width * s, height: n.size.height * s)
        }
    }
}
