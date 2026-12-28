import UIKit
import simd

/// Bedrock-style touch controls: floating joystick on the left, drag anywhere on the
/// right to look, tap to place, hold to break, plus jump / fly / hotbar / menu.
final class TouchControls: UIView {
    // Outputs read by the game every frame.
    private(set) var move = SIMD2<Double>(0, 0)
    private(set) var jumpHeld = false
    private(set) var downHeld = false
    var lookDelta = SIMD2<Double>(0, 0)          // points since last frame; game clears it

    var onPlace: (() -> Void)?
    var onBreak: (() -> Void)?
    var onToggleFly: (() -> Void)?
    var onMenu: (() -> Void)?
    var onSelect: ((Int) -> Void)?

    private var stickTouch: UITouch?
    private var stickOrigin = CGPoint.zero
    private let stickBase = UIView()
    private let stickKnob = UIView()
    private let stickRadius: CGFloat = 56

    private var lookTouch: UITouch?
    private var lookStart = CGPoint.zero
    private var lookStartTime: TimeInterval = 0
    private var lookMoved: CGFloat = 0
    private var breakTimer: Timer?

    private let jumpButton = UIButton(type: .custom)
    private let downButton = UIButton(type: .custom)
    private let flyButton = UIButton(type: .system)
    private let menuButton = UIButton(type: .system)
    private let hotbar = UIScrollView()
    private var slotViews: [UIImageView] = []
    private var lastJumpDown: TimeInterval = 0
    let crosshair = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear

        for v in [stickBase, stickKnob] {
            v.isUserInteractionEnabled = false
            v.isHidden = true
            addSubview(v)
        }
        stickBase.frame = CGRect(x: 0, y: 0, width: stickRadius * 2, height: stickRadius * 2)
        stickBase.layer.cornerRadius = stickRadius
        stickBase.backgroundColor = UIColor(white: 1, alpha: 0.15)
        stickBase.layer.borderColor = UIColor(white: 1, alpha: 0.5).cgColor
        stickBase.layer.borderWidth = 2
        stickKnob.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        stickKnob.layer.cornerRadius = 25
        stickKnob.backgroundColor = UIColor(white: 1, alpha: 0.55)

        styleRound(jumpButton, title: "Jump", size: 74)
        jumpButton.addTarget(self, action: #selector(jumpDown), for: .touchDown)
        jumpButton.addTarget(self, action: #selector(jumpUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        styleRound(downButton, title: "Down", size: 60)
        downButton.addTarget(self, action: #selector(downDown), for: .touchDown)
        downButton.addTarget(self, action: #selector(downUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        downButton.isHidden = true

        for (b, t) in [(flyButton, "Fly"), (menuButton, "Menu")] {
            b.setTitle(t, for: .normal)
            b.setTitleColor(.white, for: .normal)
            b.titleLabel?.font = .boldSystemFont(ofSize: 15)
            b.backgroundColor = UIColor(white: 0, alpha: 0.35)
            b.layer.cornerRadius = 10
            addSubview(b)
        }
        flyButton.addTarget(self, action: #selector(flyTapped), for: .touchUpInside)
        menuButton.addTarget(self, action: #selector(menuTapped), for: .touchUpInside)

        hotbar.showsHorizontalScrollIndicator = false
        hotbar.backgroundColor = UIColor(white: 0, alpha: 0.35)
        hotbar.layer.cornerRadius = 8
        addSubview(hotbar)

        crosshair.text = "+"
        crosshair.font = .systemFont(ofSize: 30, weight: .light)
        crosshair.textColor = UIColor(white: 1, alpha: 0.9)
        crosshair.textAlignment = .center
        crosshair.isUserInteractionEnabled = false
        addSubview(crosshair)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func styleRound(_ b: UIButton, title: String, size: CGFloat) {
        b.setTitle(title, for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = .boldSystemFont(ofSize: 15)
        b.backgroundColor = UIColor(white: 1, alpha: 0.18)
        b.layer.borderColor = UIColor(white: 1, alpha: 0.5).cgColor
        b.layer.borderWidth = 2
        b.layer.cornerRadius = size / 2
        b.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        addSubview(b)
    }

    func setHotbar(icons: [UIImage?], selected: Int) {
        slotViews.forEach { $0.removeFromSuperview() }
        slotViews = []
        for (i, img) in icons.enumerated() {
            let v = UIImageView(image: img)
            v.layer.magnificationFilter = .nearest
            v.contentMode = .scaleAspectFit
            v.isUserInteractionEnabled = true
            v.tag = i
            v.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(slotTapped(_:))))
            hotbar.addSubview(v)
            slotViews.append(v)
        }
        select(selected)
        setNeedsLayout()
    }

    func select(_ i: Int) {
        for v in slotViews {
            v.layer.borderWidth = v.tag == i ? 3 : 1
            v.layer.borderColor = (v.tag == i ? UIColor.white : UIColor(white: 1, alpha: 0.3)).cgColor
        }
    }

    func setFlying(_ on: Bool) {
        downButton.isHidden = !on
        flyButton.backgroundColor = on ? UIColor(red: 0.2, green: 0.5, blue: 1, alpha: 0.6) : UIColor(white: 0, alpha: 0.35)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = safeAreaInsets
        let w = bounds.width, h = bounds.height
        jumpButton.center = CGPoint(x: w - s.right - 70, y: h - max(s.bottom, 12) - 70)
        downButton.center = CGPoint(x: jumpButton.center.x - 90, y: jumpButton.center.y + 10)
        menuButton.frame = CGRect(x: w - s.right - 84, y: max(s.top, 12) + 4, width: 72, height: 36)
        flyButton.frame = CGRect(x: menuButton.frame.minX - 70, y: menuButton.frame.minY, width: 60, height: 36)
        let slot: CGFloat = 44, gap: CGFloat = 4
        let totalW = CGFloat(slotViews.count) * (slot + gap) + gap
        let barW = min(totalW, w * 0.5)
        hotbar.frame = CGRect(x: (w - barW) / 2, y: h - max(s.bottom, 8) - slot - 2 * gap, width: barW, height: slot + 2 * gap)
        hotbar.contentSize = CGSize(width: totalW, height: slot + 2 * gap)
        for (i, v) in slotViews.enumerated() {
            v.frame = CGRect(x: gap + CGFloat(i) * (slot + gap), y: gap, width: slot, height: slot)
        }
        crosshair.frame = CGRect(x: w / 2 - 20, y: h / 2 - 20, width: 40, height: 40)
    }

    // MARK: Buttons

    @objc private func jumpDown() {
        let now = CACurrentMediaTime()
        if now - lastJumpDown < 0.3 { onToggleFly?() }   // double-tap jump toggles flying
        lastJumpDown = now
        jumpHeld = true
    }
    @objc private func jumpUp() { jumpHeld = false }
    @objc private func downDown() { downHeld = true }
    @objc private func downUp() { downHeld = false }
    @objc private func flyTapped() { onToggleFly?() }
    @objc private func menuTapped() { onMenu?() }
    @objc private func slotTapped(_ g: UITapGestureRecognizer) {
        guard let i = g.view?.tag else { return }
        select(i); onSelect?(i)
    }

    // MARK: Free touches: stick on the left, look on the right

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if p.x < bounds.width * 0.4 && stickTouch == nil {
                stickTouch = t
                stickOrigin = p
                stickBase.center = p; stickKnob.center = p
                stickBase.isHidden = false; stickKnob.isHidden = false
                move = .zero
            } else if lookTouch == nil {
                lookTouch = t
                lookStart = p
                lookStartTime = t.timestamp
                lookMoved = 0
                breakTimer?.invalidate()
                breakTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                    self?.startBreaking()
                }
            }
        }
    }

    private func startBreaking() {
        guard lookTouch != nil else { return }
        onBreak?()
        breakTimer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: true) { [weak self] _ in
            guard let self = self, self.lookTouch != nil else { return }
            self.onBreak?()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self), q = t.previousLocation(in: self)
            if t === stickTouch {
                var d = CGPoint(x: p.x - stickOrigin.x, y: p.y - stickOrigin.y)
                let len = hypot(d.x, d.y)
                if len > stickRadius { d.x *= stickRadius / len; d.y *= stickRadius / len }
                stickKnob.center = CGPoint(x: stickOrigin.x + d.x, y: stickOrigin.y + d.y)
                var m = SIMD2(Double(d.x / stickRadius), Double(-d.y / stickRadius))
                if simd_length(m) < 0.12 { m = .zero }
                move = m
            } else if t === lookTouch {
                lookDelta.x += Double(p.x - q.x)
                lookDelta.y += Double(p.y - q.y)
                lookMoved += hypot(p.x - q.x, p.y - q.y)
                if lookMoved > 12 && breakTimer?.isValid == true && breakTimer?.timeInterval == 0 {
                    breakTimer?.invalidate()   // it's a look-drag, not a hold-to-break
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, cancelled: true) }

    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        for t in touches {
            if t === stickTouch {
                stickTouch = nil; move = .zero
                stickBase.isHidden = true; stickKnob.isHidden = true
            } else if t === lookTouch {
                let quick = t.timestamp - lookStartTime < 0.3 && lookMoved < 12
                lookTouch = nil
                breakTimer?.invalidate(); breakTimer = nil
                if quick && !cancelled { onPlace?() }
            }
        }
    }
}
