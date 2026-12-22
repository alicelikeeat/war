import SwiftUI
import SpriteKit
import UIKit

/// 包一层 SKView，处理触屏手势：拖动镜头、捏合缩放、点选、长按框选、从选中单位拖出路线。
struct GameView: UIViewRepresentable {
    let session: GameSession
    @EnvironmentObject var settings: GameSettings

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIView(context: Context) -> SKView {
        let v = SKView(frame: .zero)
        v.isMultipleTouchEnabled = true
        v.preferredFramesPerSecond = settings.quality.fps
        v.ignoresSiblingOrder = true
        let scene = GameScene(session: session, size: CGSize(width: 800, height: 400))
        context.coordinator.scene = scene
        context.coordinator.view = v
        v.presentScene(scene)
        context.coordinator.install(on: v)
        return v
    }

    func updateUIView(_ v: SKView, context: Context) {
        context.coordinator.scene?.apply(quality: context.coordinator.effectiveQuality(settings.quality))
        v.isPaused = session.paused && context.coordinator.scene?.session.world.over == false
        if session.paused { v.preferredFramesPerSecond = 15 }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let session: GameSession
        weak var scene: GameScene?
        weak var view: SKView?
        private var panStart: CGPoint = .zero
        private var camStart: CGPoint = .zero
        private var mode: Mode = .none
        private var boxStart: Vec2 = .zero
        private var pathPts: [Vec2] = []
        private var pinchStart: CGFloat = 1
        private var lastTap: (Date, Vec2)? = nil
        private var thermalObserver: NSObjectProtocol?
        private var hot = false
        private enum Mode { case none, camera, box, path, ghost }

        init(session: GameSession) {
            self.session = session
            super.init()
            thermalObserver = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                let s = ProcessInfo.processInfo.thermalState
                self.hot = s == .serious || s == .critical
                self.scene?.apply(quality: self.effectiveQuality(GameSettings.shared.quality))
            }
        }

        deinit { if let o = thermalObserver { NotificationCenter.default.removeObserver(o) } }

        /// 手机发烫或低电量模式时自动降到省电
        func effectiveQuality(_ q: Quality) -> Quality {
            if hot || ProcessInfo.processInfo.isLowPowerModeEnabled { return .saver }
            let s = ProcessInfo.processInfo.thermalState
            if s == .fair && q == .smooth { return .balanced }
            return q
        }

        func install(on v: SKView) {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            v.addGestureRecognizer(pan)
            let long = UILongPressGestureRecognizer(target: self, action: #selector(onLong(_:)))
            long.minimumPressDuration = 0.28
            long.allowableMovement = 12
            long.delegate = self
            v.addGestureRecognizer(long)
            let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
            v.addGestureRecognizer(tap)
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
            pinch.delegate = self
            v.addGestureRecognizer(pinch)
            let two = UITapGestureRecognizer(target: self, action: #selector(onTwoTap(_:)))
            two.numberOfTouchesRequired = 2
            v.addGestureRecognizer(two)
            let twoPan = UIPanGestureRecognizer(target: self, action: #selector(onTwoPan(_:)))
            twoPan.minimumNumberOfTouches = 2
            twoPan.delegate = self
            v.addGestureRecognizer(twoPan)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool {
            (g is UIPinchGestureRecognizer && o is UIPanGestureRecognizer) || (o is UIPinchGestureRecognizer && g is UIPanGestureRecognizer)
        }

        private func worldPoint(_ g: UIGestureRecognizer) -> Vec2? {
            guard let v = view, let s = scene else { return nil }
            let p = s.convertPoint(fromView: g.location(in: v))
            return s.worldPoint(p)
        }

        @objc func onTap(_ g: UITapGestureRecognizer) {
            guard let s = scene, let p = worldPoint(g) else { return }
            if session.placing {
                let d = GameData.building(session.world.player(session.me).faction, session.world.player(session.me).buildJob?.kind ?? .power)
                if session.place(at: s.ghostOrigin(p, size: d.size)) { s.updateGhost(at: nil) } else { s.updateGhost(at: p) }
                return
            }
            var dbl = false
            if let lt = lastTap, Date().timeIntervalSince(lt.0) < 0.32, lt.1.dist(p) < 1.2 { dbl = true }
            lastTap = (Date(), p)
            session.tapWorld(p, doubleTap: dbl, visibleRect: s.visibleWorldRect)
        }

        @objc func onTwoTap(_ g: UITapGestureRecognizer) {
            session.selection = []; session.selectedBuilding = nil
            session.placing = false; scene?.updateGhost(at: nil)
            session.refreshHUD(force: true)
        }

        @objc func onPan(_ g: UIPanGestureRecognizer) {
            guard let s = scene, let v = view else { return }
            let loc = g.location(in: v)
            switch g.state {
            case .began:
                guard mode == .none else { return }
                let wp = s.worldPoint(s.convertPoint(fromView: loc))
                if session.placing { mode = .ghost; s.updateGhost(at: wp); return }
                if session.boxMode { mode = .box; boxStart = wp; drawBox(wp, wp); return }
                if !session.selection.isEmpty && session.isSelectedUnit(at: wp) {
                    mode = .path; pathPts = [wp]; drawPath(); return
                }
                mode = .camera
                panStart = loc; camStart = s.cam.position
            case .changed:
                let wp = s.worldPoint(s.convertPoint(fromView: loc))
                switch mode {
                case .camera:
                    let sp = CGFloat(GameSettings.shared.cameraSpeed)
                    let d = CGPoint(x: (loc.x - panStart.x) * s.cam.xScale * sp, y: (loc.y - panStart.y) * s.cam.xScale * sp)
                    s.cam.position = CGPoint(x: camStart.x - d.x, y: camStart.y + d.y)
                    s.clampCamera()
                case .ghost: s.updateGhost(at: wp)
                case .box: drawBox(boxStart, wp)
                case .path:
                    if let l = pathPts.last, l.dist(wp) > 0.4 { pathPts.append(wp); drawPath() }
                default: break
                }
            case .ended, .cancelled, .failed:
                let wp = s.worldPoint(s.convertPoint(fromView: loc))
                switch mode {
                case .box: session.boxSelect(boxStart, wp); s.boxNode.isHidden = true; session.boxMode = false
                case .path:
                    s.pathNode.isHidden = true
                    if pathPts.count > 2 { session.drawPath(pathPts) } else { session.tapWorld(wp, doubleTap: false, visibleRect: s.visibleWorldRect) }
                case .ghost: s.updateGhost(at: wp)
                default: break
                }
                mode = .none
            default: break
            }
        }

        @objc func onLong(_ g: UILongPressGestureRecognizer) {
            guard let s = scene, let v = view else { return }
            let wp = s.worldPoint(s.convertPoint(fromView: g.location(in: v)))
            switch g.state {
            case .began:
                guard mode == .none || mode == .camera, !session.placing else { return }
                mode = .box; boxStart = wp; drawBox(wp, wp)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .changed:
                if mode == .box { drawBox(boxStart, wp) }
            case .ended, .cancelled:
                if mode == .box { session.boxSelect(boxStart, wp); s.boxNode.isHidden = true }
                mode = .none
            default: break
            }
        }

        @objc func onPinch(_ g: UIPinchGestureRecognizer) {
            guard let s = scene else { return }
            switch g.state {
            case .began: pinchStart = s.cam.xScale
            case .changed:
                let sc = min(2.6, max(0.55, pinchStart / g.scale))
                s.cam.setScale(sc)
                s.clampCamera()
            default: break
            }
        }

        @objc func onTwoPan(_ g: UIPanGestureRecognizer) {
            guard let s = scene, let v = view else { return }
            let t = g.translation(in: v)
            s.cam.position = CGPoint(x: s.cam.position.x - t.x * s.cam.xScale, y: s.cam.position.y + t.y * s.cam.xScale)
            g.setTranslation(.zero, in: v)
            s.clampCamera()
        }

        private func drawBox(_ a: Vec2, _ b: Vec2) {
            guard let s = scene else { return }
            let pa = s.scenePoint(a), pb = s.scenePoint(b)
            s.boxNode.path = CGPath(rect: CGRect(x: min(pa.x, pb.x), y: min(pa.y, pb.y), width: abs(pa.x - pb.x), height: abs(pa.y - pb.y)), transform: nil)
            s.boxNode.isHidden = false
        }

        private func drawPath() {
            guard let s = scene, let first = pathPts.first else { return }
            let path = CGMutablePath()
            path.move(to: s.scenePoint(first))
            for p in pathPts.dropFirst() { path.addLine(to: s.scenePoint(p)) }
            s.pathNode.path = path
            s.pathNode.isHidden = false
        }
    }
}
