import Metal
import SceneKit
import SwiftUI
import UIKit

struct RenderSettings: DynamicProperty {
    // Run before AppStorage reads the new key, once per process.
    private static let initialQuality: Int = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "ios.graphicsQuality") == nil,
           let smoothing = defaults.object(forKey: "ios.smoothing") as? Bool {
            defaults.set(smoothing ? 1 : 0, forKey: "ios.graphicsQuality")
        }
        return 1
    }()

    @AppStorage("ios.graphicsQuality") private var savedQuality = RenderSettings.initialQuality
    @AppStorage("ios.frameRate") private var savedFrameRate = 30

    var quality: Int { (0...2).contains(savedQuality) ? savedQuality : 1 }
    var qualitySelection: Binding<Int> {
        Binding(get: { quality }, set: { savedQuality = $0 })
    }

    @MainActor private var activeScreen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen
    }

    @MainActor private func rates(on screen: UIScreen?) -> [Int] {
        let maximum = screen?.maximumFramesPerSecond ?? 60
        return [30, 60, 90, 120].filter { $0 <= maximum }
    }

    @MainActor var frameRates: [Int] { rates(on: activeScreen) }
    @MainActor var frameRate: Int { frameRates.last { $0 <= savedFrameRate } ?? 30 }
    @MainActor var frameRateSelection: Binding<Int> {
        Binding(get: { frameRate }, set: { savedFrameRate = $0 })
    }

    @MainActor func apply(to view: SCNView) {
        let screen = view.window?.windowScene?.screen ?? activeScreen
        let fps = rates(on: screen).last { $0 <= savedFrameRate } ?? 30
        if view.preferredFramesPerSecond != fps { view.preferredFramesPerSecond = fps }

        let mode: SCNAntialiasingMode
        if quality == 2, view.device?.supportsTextureSampleCount(4) == true {
            mode = .multisampling4X
        } else if quality > 0, view.device?.supportsTextureSampleCount(2) != false {
            mode = .multisampling2X
        } else {
            mode = .none
        }
        if view.antialiasingMode != mode { view.antialiasingMode = mode }
    }
}

private struct PortViewport: UIViewRepresentable {
    let port: PortScene
    var rendering: RenderSettings
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = port.scene
        view.pointOfView = port.camera
        view.backgroundColor = .black
        rendering.apply(to: view)
        return view
    }
    func updateUIView(_ uiView: SCNView, context: Context) {
        rendering.apply(to: uiView)
    }
}

struct PortView: View {
    let nickname: String
    var rendering = RenderSettings()
    @StateObject private var port = PortScene()

    private func key(_ button: DriveInput.Button, _ title: String, _ label: String, _ id: String) -> some View {
        let cycle = port.inputID
        return DriveButton(title, label: label, side: controlSize == 0 ? 44 : controlSize == 2 ? 56 : 48,
                    identifier: "port.drive." + id) { held in
            guard port.inputID == cycle else { return }
            port.pedals.set(button, pressed: held && port.driving && scenePhase == .active)
        }
        .id(cycle)
        .allowsHitTesting(scenePhase == .active)
    }
    @AppStorage("ios.controls") private var controlSize = 1
    @GestureState private var orbitDrag: CGFloat = 0
    @GestureState private var zoomGesture: CGFloat = 1
    @State private var previousOrbit: CGFloat = 0
    @State private var previousZoom: CGFloat = 1
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            PortViewport(port: port, rendering: rendering)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8)
                    .updating($orbitDrag) { value, state, _ in state = value.translation.width }
                    .onChanged { value in
                        let dx = value.translation.width - previousOrbit
                        previousOrbit = value.translation.width
                        port.rotateCamera(by: Float(-dx) * 0.008)
                    }
                    .onEnded { _ in previousOrbit = 0 })
                .simultaneousGesture(MagnificationGesture()
                    .updating($zoomGesture) { value, state, _ in state = value }
                    .onChanged { value in
                        port.zoomCamera(by: Double(value / previousZoom))
                        previousZoom = value
                    }
                    .onEnded { _ in previousZoom = 1 })
                .onChange(of: orbitDrag) { if $0 == 0 { previousOrbit = 0 } }
                .onChange(of: zoomGesture) { if $0 == 1 { previousZoom = 1 } }
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Учебный порт").font(.title3.bold()).accessibilityIdentifier("portTitle")
                        Text("\(nickname) · Доставлено: \(port.count)").font(.caption.monospacedDigit())
                    }.padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    Spacer()
                    Button { port.resetCamera() } label: {
                        Image(systemName: "viewfinder").font(.headline).frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Сбросить камеру").accessibilityIdentifier("resetPortCamera")
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Выйти в лаунчер").accessibilityIdentifier("exitPort")
                }
                Text(port.holding ? "Отнеси ящик на отмеченную площадку" : "Подойди к ящику в золотом кольце")
                    .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 13).padding(.vertical, 7).background(.thinMaterial, in: Capsule())
                Text("Поворот камеры — свайп, масштаб — двумя пальцами")
                    .font(.caption2).padding(5).background(.thinMaterial, in: Capsule())
                Spacer()
                HStack(alignment: .bottom) {
                    if port.driving {
                        HStack(spacing: 4) {
                            key(.left, "◀", "Руль влево", "left")
                            key(.right, "▶", "Руль вправо", "right")
                        }
                    } else {
                        let cycle = port.inputID
                        WalkStick(controlSize: controlSize, identifier: "portStick", label: "Джойстик ходьбы") { x, down in
                            guard port.inputID == cycle else { return }
                            port.input = scenePhase == .active ? PortPoint(x: Float(x), z: Float(down)) : .zero
                        }
                        .allowsHitTesting(scenePhase == .active)
                        .id(cycle)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        if port.driving {
                            Text("\(port.speedKPH) км/ч").font(.headline.monospacedDigit())
                            Button("Выйти") { port.toggleVehicle() }
                                .buttonStyle(.borderedProminent).accessibilityIdentifier("exitVehicle")
                                .disabled(!port.canUseVehicle)
                            HStack(spacing: 4) {
                                key(.brake, "Тормоз", "Тормоз и задний ход", "brake")
                                key(.gas, "Газ", "Газ", "gas")
                            }
                        } else {
                            Button("Прыжок") { port.jump() }
                                .buttonStyle(.bordered).disabled(!port.canJump)
                                .accessibilityIdentifier("portJump")
                            Button("За руль") { port.toggleVehicle() }
                                .buttonStyle(.bordered).disabled(!port.canUseVehicle)
                                .accessibilityIdentifier("enterVehicle")
                            Button(port.holding ? "Сдать ящик" : "Взять ящик") { port.interact() }
                                .font(.headline).buttonStyle(.borderedProminent)
                                .disabled(!port.inRange)
                        }
                    }.padding(8).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }.padding(.horizontal, 18).padding(.vertical, 10)
        }
        .foregroundStyle(.white)
        .background {
            GeometryReader { frame in
                Color.clear.onChange(of: frame.size.width > frame.size.height) { _ in
                    port.clearInput()
                    previousOrbit = 0
                    previousZoom = 1
                }
            }
        }
        .onAppear { if scenePhase == .active { port.start(fps: rendering.frameRate) } }
        .onChange(of: rendering.frameRate) { fps in
            if scenePhase == .active { port.start(fps: fps) }
        }
        .onChange(of: scenePhase) { state in
            if state == .active { port.start(fps: rendering.frameRate) }
            else { port.stop(); previousOrbit = 0; previousZoom = 1 }
        }
        .onDisappear { port.stop() }
    }
}
