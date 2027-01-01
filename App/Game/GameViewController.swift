import UIKit
import MetalKit
import UniformTypeIdentifiers
import simd

final class GameViewController: UIViewController, UIDocumentPickerDelegate {
    private var mtkView: MTKView!
    private var renderer: Renderer!
    private var world: World!
    private let player = Player()
    private let controls = TouchControls()
    private let hud = UILabel()
    private let toast = UILabel()
    private var selected = 0
    private var target: RayHit?
    private var saveTimer: Double = 0
    private var hudTimer: Double = 0
    private var labTime: Double = 0
    private let labDemo = UserDefaults.standard.bool(forKey: "labDemo")

    private var renderDistance: Int {
        get { let v = UserDefaults.standard.integer(forKey: "renderDistance"); return v == 0 ? 6 : v }
        set { UserDefaults.standard.set(newValue, forKey: "renderDistance"); renderer.renderDistance = newValue }
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    private var setupView: UIView?
    private var titleView: TitleView?
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        toast.font = .boldSystemFont(ofSize: 15)
        toast.textColor = .white
        toast.backgroundColor = UIColor(white: 0, alpha: 0.55)
        toast.textAlignment = .center
        toast.numberOfLines = 0
        toast.layer.cornerRadius = 10
        toast.clipsToBounds = true
        toast.alpha = 0
        if TexturePack.isReady { showTitle() } else { showSetup() }
        view.addSubview(toast)
        if UserDefaults.standard.bool(forKey: "labDownloadJar") && !TexturePack.isReady {
            // Lab only: the Simulator check can't sign in, so it tests the download and import on their own.
            Task { @MainActor in
                do { try await self.downloadAndImport() } catch { Log.write("Lab download failed: \(error)") }
            }
        }
    }

    private func startGame() {
        started = true
        mtkView = MTKView(frame: view.bounds, device: MTLCreateSystemDefaultDevice())
        mtkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mtkView.preferredFramesPerSecond = 60
        view.addSubview(mtkView)
        guard let r = Renderer(view: mtkView) else {
            showFatal("This device can't run Metal, which Onyx needs.")
            return
        }
        renderer = r
        renderer.renderDistance = renderDistance
        mtkView.delegate = renderer

        startWorld(newSeed: false)

        controls.frame = view.bounds
        controls.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controls)
        controls.onPlace = { [weak self] in self?.placeBlock() }
        controls.onBreak = { [weak self] in self?.breakBlock() }
        controls.onToggleFly = { [weak self] in
            guard let self = self else { return }
            self.player.flying.toggle()
            self.player.vel.y = 0
            self.controls.setFlying(self.player.flying)
        }
        controls.onMenu = { [weak self] in self?.showMenu() }
        controls.onSelect = { [weak self] i in self?.selected = i }
        refreshHotbar()

        hud.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        hud.textColor = .white
        hud.shadowColor = .black
        hud.shadowOffset = CGSize(width: 1, height: 1)
        hud.numberOfLines = 2
        view.addSubview(hud)
        view.bringSubviewToFront(toast)

        renderer.camera = { [weak self] in
            guard let p = self?.player else { return (.zero, 0, 0) }
            return (SIMD3<Float>(p.eyePos), Float(p.yaw), Float(p.pitch))
        }
        renderer.underwater = { [weak self] in
            guard let self = self else { return false }
            let e = self.player.eyePos
            return self.world.block(Int(floor(e.x)), Int(floor(e.y)), Int(floor(e.z))) == .water
        }
        renderer.onUpdate = { [weak self] dt in self?.tick(dt) }

        NotificationCenter.default.addObserver(self, selector: #selector(saveNow), name: UIApplication.willResignActiveNotification, object: nil)
        if !UserDefaults.standard.bool(forKey: "seenHelp") || labDemo {
            UserDefaults.standard.set(true, forKey: "seenHelp")
            showToast("Left side: move · Right side: drag to look\nTap: place · Hold: break · Double-tap Jump: fly", seconds: 6)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let s = view.safeAreaInsets
        hud.frame = CGRect(x: max(s.left, 12), y: max(s.top, 8), width: 420, height: 32)
        toast.frame = CGRect(x: view.bounds.midX - 230, y: view.bounds.height * 0.18, width: 460, height: 64)
    }

    // MARK: First launch: Onyx needs the player's own Minecraft Java files

    private func showSetup() {
        let v = UIView(frame: view.bounds)
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.backgroundColor = UIColor(red: 0.07, green: 0.07, blue: 0.1, alpha: 1)
        let title = UILabel()
        title.text = "Onyx"
        title.font = .systemFont(ofSize: 44, weight: .heavy)
        title.textColor = .white
        let body = UILabel()
        body.numberOfLines = 0
        body.textAlignment = .center
        body.textColor = UIColor(white: 0.85, alpha: 1)
        body.font = .systemFont(ofSize: 15)
        body.text = """
        Onyx runs on your own Minecraft Java Edition files.
        Sign in with the Microsoft account that owns Java Edition and Onyx downloads them,
        or pick your client .jar (.minecraft/versions/<version>/<version>.jar) or a Java resource pack.
        """
        let signIn = UIButton(type: .system)
        signIn.setTitle("  Sign in with Microsoft  ", for: .normal)
        signIn.titleLabel?.font = .boldSystemFont(ofSize: 18)
        signIn.setTitleColor(.white, for: .normal)
        signIn.backgroundColor = UIColor(red: 0.25, green: 0.55, blue: 0.3, alpha: 1)
        signIn.layer.cornerRadius = 12
        signIn.contentEdgeInsets = UIEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        signIn.addTarget(self, action: #selector(signInTapped), for: .touchUpInside)
        let button = UIButton(type: .system)
        button.setTitle("  Choose my Minecraft .jar  ", for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = UIColor(white: 1, alpha: 0.15)
        button.layer.cornerRadius = 12
        button.contentEdgeInsets = UIEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        button.addTarget(self, action: #selector(pickPackTapped), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [title, body, signIn, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: v.widthAnchor, multiplier: 0.8),
        ])
        view.addSubview(v)
        setupView = v
    }

    @objc private func pickPackTapped() { pickPack() }
    @objc private func signInTapped() { signIn() }

    // MARK: Microsoft sign-in: check the account owns Java Edition, then download it

    private var signInTask: Task<Void, Never>?

    private func signIn() {
        signInTask?.cancel()
        signInTask = Task { @MainActor in
            do {
                let dc = try await JavaAccount.startSignIn()
                let a = UIAlertController(title: "Sign in with Microsoft",
                                          message: "Go to \(dc.verificationURI.absoluteString) and enter this code:\n\n\(dc.userCode)\n\nOnyx carries on by itself once you've signed in.",
                                          preferredStyle: .alert)
                a.addAction(UIAlertAction(title: "Copy code and open", style: .default) { _ in
                    UIPasteboard.general.string = dc.userCode
                    UIApplication.shared.open(dc.verificationURI)
                })
                a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.signInTask?.cancel() })
                self.present(a, animated: true)
                let (token, name) = try await JavaAccount.finishSignIn(dc)
                if self.presentedViewController === a { a.dismiss(animated: true) }
                self.showToast("Signed in as \(name ?? "your account"). Checking for Java Edition…", seconds: 30)
                guard try await JavaAccount.ownsJava(token: token, hasProfile: name != nil) else { throw JavaAccount.Failure.doesNotOwnJava }
                try await self.downloadAndImport()
            } catch is CancellationError {
            } catch {
                Log.write("Sign-in failed: \(error)")
                if self.presentedViewController is UIAlertController { self.dismiss(animated: true) }
                self.showToast((error as? LocalizedError)?.errorDescription ?? "Sign-in failed (\(error)).", seconds: 7)
            }
        }
    }

    private func downloadAndImport() async throws {
        let jar = try await JavaAccount.downloadLatestClient { [weak self] msg in
            DispatchQueue.main.async { self?.showToast(msg, seconds: 120) }
        }
        let n = try await Task.detached { try TexturePack.importPack(from: jar) }.value
        try? FileManager.default.removeItem(at: jar)   // only the textures are kept
        filesImported(n)
    }

    private func filesImported(_ n: Int) {
        setupView?.removeFromSuperview()
        setupView = nil
        if started { reloadTextures() } else { showTitle() }
        showToast("Loaded \(n) of \(Block.allTextureKeys.count) textures from \(TexturePack.importedName)")
    }

    private func showFilesMenu() {
        let a = UIAlertController(title: "Minecraft files", message: "Now using: \(TexturePack.importedName)", preferredStyle: .actionSheet)
        a.addAction(UIAlertAction(title: "Sign in with Microsoft and download Java", style: .default) { [weak self] _ in self?.signIn() })
        a.addAction(UIAlertAction(title: "Choose a .jar or resource pack", style: .default) { [weak self] _ in self?.pickPack() })
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(a, animated: true)
    }

    // MARK: Title screen

    private func showTitle() {
        titleView?.removeFromSuperview()
        let t = TitleView(frame: view.bounds)
        t.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        t.onPlay = { [weak self] in self?.play() }
        t.onOptions = { [weak self] in self?.showTitleOptions() }
        t.onChangeFiles = { [weak self] in self?.showFilesMenu() }
        view.addSubview(t)
        view.bringSubviewToFront(toast)
        titleView = t
        if labDemo {
            // Lab only: press Singleplayer by itself so the Simulator check reaches the world.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.play() }
        }
    }

    private func play() {
        titleView?.removeFromSuperview()
        titleView = nil
        if !started { startGame() }
    }

    private func showTitleOptions() {
        let a = UIAlertController(title: "Options", message: "Files: \(TexturePack.importedName)", preferredStyle: .actionSheet)
        a.addAction(UIAlertAction(title: "Render distance: \(renderDistance) chunks", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let options = [4, 6, 8, 10]
            let i = options.firstIndex(of: self.renderDistance) ?? 1
            UserDefaults.standard.set(options[(i + 1) % options.count], forKey: "renderDistance")
            self.showToast("Render distance \(self.renderDistance)")
        })
        a.addAction(UIAlertAction(title: "Use different Minecraft files", style: .default) { [weak self] _ in
            DispatchQueue.main.async { self?.showFilesMenu() }
        })
        a.addAction(UIAlertAction(title: "New world", style: .destructive) { [weak self] _ in self?.confirmNewWorld() })
        a.addAction(UIAlertAction(title: "Done", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(a, animated: true)
    }

    private func quitToTitle() {
        saveNow()
        mtkView?.delegate = nil
        mtkView?.removeFromSuperview()
        controls.removeFromSuperview()
        hud.removeFromSuperview()
        renderer = nil
        world = nil
        started = false
        showTitle()
    }

    // MARK: World

    private func startWorld(newSeed: Bool) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("World", isDirectory: true)
        var seed = UInt64(UserDefaults.standard.string(forKey: "worldSeed") ?? "") ?? 0
        if newSeed || seed == 0 {
            if newSeed { try? FileManager.default.removeItem(at: dir) }
            seed = UInt64.random(in: 1...UInt64.max)
            UserDefaults.standard.set(String(seed), forKey: "worldSeed")
            UserDefaults.standard.removeObject(forKey: "playerPos")
        }
        if let w = world {
            for p in w.chunks.keys { renderer.remove(p) }
        }
        world = World(seed: seed, saveDir: dir)
        Log.write("World seed \(seed)")

        if let saved = UserDefaults.standard.array(forKey: "playerPos") as? [Double], saved.count == 5 {
            player.pos = SIMD3(saved[0], saved[1], saved[2]); player.yaw = saved[3]; player.pitch = saved[4]
        } else {
            // Find dry land near the origin.
            var spawn = (0, 0)
            search: for r in 0..<40 {
                for (x, z) in [(r * 8, 0), (0, r * 8), (-r * 8, 0), (0, -r * 8)] where world.terrainHeight(x, z) > SEA_LEVEL + 1 {
                    spawn = (x, z); break search
                }
            }
            player.pos = SIMD3(Double(spawn.0) + 0.5, Double(world.terrainHeight(spawn.0, spawn.1) + 1), Double(spawn.1) + 0.5)
            player.yaw = 0; player.pitch = -0.2
        }
        player.vel = .zero
        player.flying = false
        controls.setFlying(false)
        // Load the spawn area straight away so the player has ground under them.
        let cx = floorDiv(Int(floor(player.pos.x)), CHUNK_W), cz = floorDiv(Int(floor(player.pos.z)), CHUNK_W)
        for dz in -2...2 { for dx in -2...2 { world.loadChunk(ChunkPos(x: cx + dx, z: cz + dz)) } }
        // A saved position inside newly generated terrain: lift the player out.
        let fx = Int(floor(player.pos.x)), fz = Int(floor(player.pos.z))
        while world.block(fx, Int(floor(player.pos.y)), fz).isSolid || world.block(fx, Int(floor(player.pos.y)) + 1, fz).isSolid {
            player.pos.y += 1
            if player.pos.y > Double(CHUNK_H) { break }
        }
    }

    private func streamChunks() {
        let cx = floorDiv(Int(floor(player.pos.x)), CHUNK_W), cz = floorDiv(Int(floor(player.pos.z)), CHUNK_W)
        let r = renderDistance + 1   // load one ring further than we draw

        // Load the nearest missing chunk or two this frame.
        var missing: [(Int, ChunkPos)] = []
        for dz in -r...r { for dx in -r...r {
            let d = dx * dx + dz * dz
            if d > r * r { continue }
            let p = ChunkPos(x: cx + dx, z: cz + dz)
            if world.chunks[p] == nil { missing.append((d, p)) }
        } }
        missing.sort { $0.0 < $1.0 }
        for (_, p) in missing.prefix(2) { world.loadChunk(p) }

        // Mesh dirty chunks whose neighbours are all loaded, nearest first.
        let drawR = renderDistance
        var dirty: [(Int, Chunk)] = []
        for c in world.chunks.values where c.dirty {
            let dx = c.pos.x - cx, dz = c.pos.z - cz
            let d = dx * dx + dz * dz
            if d > drawR * drawR { continue }
            let p = c.pos
            if world.chunks[ChunkPos(x: p.x + 1, z: p.z)] == nil || world.chunks[ChunkPos(x: p.x - 1, z: p.z)] == nil ||
               world.chunks[ChunkPos(x: p.x, z: p.z + 1)] == nil || world.chunks[ChunkPos(x: p.x, z: p.z - 1)] == nil { continue }
            dirty.append((d, c))
        }
        dirty.sort { $0.0 < $1.0 }
        for (_, c) in dirty.prefix(2) {
            c.dirty = false
            renderer.upload(Mesher.build(chunk: c, world: world, tiles: renderer.atlas.tiles), for: c.pos)
        }

        // Drop far chunks.
        let far = r + 2
        for p in Array(world.chunks.keys) where abs(p.x - cx) > far || abs(p.z - cz) > far {
            world.unloadChunk(p)
            renderer.remove(p)
        }
    }

    // MARK: Frame

    private func tick(_ dt: Double) {
        guard world != nil else { return }
        var move = controls.move
        var look = controls.lookDelta
        controls.lookDelta = .zero
        var jump = controls.jumpHeld

        if labDemo {
            // Lab-only autopilot for the Simulator check: walk, look around, break and place.
            labTime += dt
            move = SIMD2(0, labTime > 2 && labTime < 9 ? 1 : 0)
            look = SIMD2(labTime > 9 && labTime < 13 ? 60 * dt * 10 : 0, 0)
            jump = labTime > 4 && labTime < 4.2
            if labTime > 13.5 && labTime - dt <= 13.5 { player.pitch = -0.6 }
            if labTime > 14 && labTime - dt <= 14 { breakBlock() }
            if labTime > 15 && labTime - dt <= 15 { placeBlock() }
        }

        player.yaw -= look.x * 0.006
        player.pitch = max(-1.55, min(1.55, player.pitch - look.y * 0.006))
        player.update(dt: dt, move: move, jump: jump, down: controls.downHeld, world: world)
        if !player.flying { controls.setFlying(false) }

        streamChunks()

        target = player.raycast(world: world)
        renderer.highlight = target.map { SIMD3<Int32>(Int32($0.x), Int32($0.y), Int32($0.z)) }

        hudTimer += dt
        if hudTimer > 0.25 {
            hudTimer = 0
            let p = player.pos
            hud.text = String(format: "Onyx  %.0f fps\nX %.1f  Y %.1f  Z %.1f", renderer.fps, p.x, p.y, p.z)
        }
        saveTimer += dt
        if saveTimer > 30 { saveTimer = 0; saveNow() }
    }

    // MARK: Building

    private func breakBlock() {
        guard let t = target else { return }
        if world.block(t.x, t.y, t.z) == .bedrock { return }
        world.setBlock(t.x, t.y, t.z, .air)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func placeBlock() {
        guard let t = target else { return }
        let x = t.x + t.nx, y = t.y + t.ny, z = t.z + t.nz
        let existing = world.block(x, y, z)
        guard existing == .air || existing == .water else { return }
        let b = Block.placeable[selected]
        if b.isSolid && player.overlaps(x, y, z) { return }
        world.setBlock(x, y, z, b)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @objc func saveNow() {
        guard world != nil else { return }
        world.saveAll()
        let p = player.pos
        UserDefaults.standard.set([p.x, p.y, p.z, player.yaw, player.pitch], forKey: "playerPos")
    }

    // MARK: UI

    private func refreshHotbar() {
        controls.setHotbar(icons: Block.placeable.map { renderer.atlas.icon(for: $0) }, selected: selected)
    }

    private func showToast(_ text: String, seconds: Double = 2.5) {
        toast.text = text
        UIView.animate(withDuration: 0.2) { self.toast.alpha = 1 }
        UIView.animate(withDuration: 0.4, delay: seconds, options: []) { self.toast.alpha = 0 }
    }

    private func showFatal(_ text: String) {
        let l = UILabel(frame: view.bounds.insetBy(dx: 40, dy: 40))
        l.text = text; l.textColor = .white; l.numberOfLines = 0; l.textAlignment = .center
        view.addSubview(l)
    }

    private func showMenu() {
        let a = UIAlertController(title: "Onyx", message: "Textures: \(TexturePack.importedName)", preferredStyle: .actionSheet)
        a.addAction(UIAlertAction(title: "Change Minecraft files", style: .default) { [weak self] _ in
            DispatchQueue.main.async { self?.showFilesMenu() }
        })
        a.addAction(UIAlertAction(title: "Render distance: \(renderDistance) chunks", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let options = [4, 6, 8, 10]
            let i = options.firstIndex(of: self.renderDistance) ?? 1
            self.renderDistance = options[(i + 1) % options.count]
            self.showToast("Render distance \(self.renderDistance)")
        })
        a.addAction(UIAlertAction(title: player.flying ? "Stop flying" : "Fly", style: .default) { [weak self] _ in
            self?.controls.onToggleFly?()
        })
        a.addAction(UIAlertAction(title: "New world", style: .destructive) { [weak self] _ in self?.confirmNewWorld() })
        a.addAction(UIAlertAction(title: "Share log", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let vc = UIActivityViewController(activityItems: [Log.url], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = self.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: self.view.bounds.maxX - 60, y: 40, width: 1, height: 1)
            self.present(vc, animated: true)
        })
        a.addAction(UIAlertAction(title: "Save and quit to title", style: .default) { [weak self] _ in self?.quitToTitle() })
        a.addAction(UIAlertAction(title: "Resume", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.maxX - 60, y: 40, width: 1, height: 1)
        present(a, animated: true)
    }

    private func confirmNewWorld() {
        let a = UIAlertController(title: "New world?", message: "This deletes your current world.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "Delete and start fresh", style: .destructive) { [weak self] _ in
            self?.startWorld(newSeed: true)
        })
        present(a, animated: true)
    }

    private func pickPack() {
        var types: [UTType] = [.zip, .archive, .data]
        if let jar = UTType("com.sun.java-archive") { types.insert(jar, at: 0) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        showToast("Reading \(url.lastPathComponent)…", seconds: 30)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try TexturePack.importPack(from: url) }
            DispatchQueue.main.async {
                switch result {
                case .success(let n):
                    self.filesImported(n)
                case .failure(let e):
                    Log.write("Import failed: \(e)")
                    self.showToast((e as? LocalizedError)?.errorDescription ?? "Couldn't read that file (\(e)).", seconds: 6)
                }
            }
        }
    }

    private func reloadTextures() {
        renderer.reloadAtlas()
        refreshHotbar()
    }
}
