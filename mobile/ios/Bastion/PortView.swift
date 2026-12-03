import SceneKit
import SwiftUI

private struct PortViewport: UIViewRepresentable {
    let port: PortScene
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = port.scene
        view.pointOfView = port.camera
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 30
        return view
    }
    func updateUIView(_ uiView: SCNView, context: Context) { }
}

struct PortView: View {
    let nickname: String
    @StateObject private var port = PortScene()
    @GestureState private var orbitDrag: CGFloat = 0
    @GestureState private var zoomGesture: CGFloat = 1
    @State private var previousOrbit: CGFloat = 0
    @State private var previousZoom: CGFloat = 1
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            PortViewport(port: port)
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
                    PortStick { port.input = $0 }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        if port.driving {
                            Text("\(port.speedKPH) км/ч").font(.headline.monospacedDigit())
                            Button("Выйти") { port.toggleVehicle() }
                                .buttonStyle(.borderedProminent).accessibilityIdentifier("exitVehicle")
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
        .onAppear { if scenePhase == .active { port.start() } }
        .onChange(of: scenePhase) { state in
            if state == .active { port.start() } else { port.stop(); previousOrbit = 0; previousZoom = 1 }
        }
        .onDisappear { port.stop() }
    }
}

private struct PortStick: View {
    let move: (PortPoint) -> Void
    @State private var offset = CGSize.zero
    private let radius: CGFloat = 49

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.36)).overlay { Circle().strokeBorder(.white.opacity(0.48), lineWidth: 2) }
            Circle().fill(.white.opacity(0.72)).frame(width: 38, height: 38).offset(offset)
        }
        .frame(width: radius * 2, height: radius * 2)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { touch in
            let x = (touch.location.x - radius) / radius
            let y = (touch.location.y - radius) / radius
            let scale = max(1, hypot(x, y))
            offset = CGSize(width: x / scale * 27, height: y / scale * 27)
            move(PortPoint(x: Float(x / scale), z: Float(y / scale)))
        }.onEnded { _ in offset = .zero; move(.zero) })
        .onDisappear { move(.zero) }
        .accessibilityLabel("Джойстик ходьбы")
    }
}
