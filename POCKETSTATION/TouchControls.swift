import SwiftUI
import UIKit

struct TouchControlButton: Identifiable, Codable, Equatable {
    var id: String
    var buttonID: UInt16
    var label: String
    var x: Double
    var y: Double
    var size: Double

    static let choices: [(UInt16, String)] = [(4,"↑"),(5,"↓"),(6,"←"),(7,"→"),(0,"B"),(8,"A"),(1,"Y"),(9,"X"),(10,"L"),(11,"R"),(2,"SELECT"),(3,"START"),(12,"L2"),(13,"R2"),(14,"L3"),(15,"R3"),(16,"STICK")]

    static func defaults(for system: String) -> [TouchControlButton] {
        let ids: [UInt16] = (system == "Game Boy" || system == "Game Boy Color" || system == "Game Gear" || system == "Sega Master System" || system == "SG-1000") ? [4,5,6,7,0,8,2,3] :
            (system == "Game Boy Advance") ? [4,5,6,7,0,8,10,11,2,3] :
            (system == "PSP") ? [4,5,6,7,0,8,1,9,10,11,2,3,16] :
            (system == "Nintendo DS") ? [4,5,6,7,0,8,1,9,10,11,2,3] :
            (system == "Nintendo 64" || system == "PlayStation") ? [4,5,6,7,0,8,1,9,10,11,2,3,12,13,16] :
            [4,5,6,7,0,8,1,9,10,11,2,3,12,13]
        let positions: [(Double, Double, Double)] = [(0.18,0.43,0.10),(0.18,0.77,0.10),(0.08,0.60,0.10),(0.28,0.60,0.10),(0.76,0.70,0.115),(0.88,0.53,0.115),(0.64,0.53,0.10),(0.76,0.36,0.10),(0.16,0.15,0.09),(0.84,0.15,0.09),(0.42,0.89,0.07),(0.58,0.89,0.07),(0.31,0.15,0.08),(0.69,0.15,0.08),(0.40,0.73,0.08),(0.60,0.73,0.08),(0.18,0.60,0.16)]
        return choices.enumerated().compactMap { index, item in
            guard ids.contains(item.0) else { return nil }
            let p = positions[index]
            return TouchControlButton(id: "btn-\(item.0)", buttonID: item.0, label: item.1, x: p.0, y: p.1, size: p.2)
        }
    }
}

struct CustomTouchController: UIViewRepresentable {
    var controls: [TouchControlButton]
    var opacity: Double
    var editing: Bool
    var onButton: (UInt16, Bool) -> Void
    var onAnalog: (Float, Float) -> Void
    var onChange: ([TouchControlButton]) -> Void

    func makeUIView(context: Context) -> CustomTouchPadView {
        let view = CustomTouchPadView()
        view.isMultipleTouchEnabled = true
        return view
    }
    func updateUIView(_ view: CustomTouchPadView, context: Context) {
        view.controls = controls
        view.opacityLevel = CGFloat(opacity)
        view.editing = editing
        view.onButton = onButton
        view.onAnalog = onAnalog
        view.onChange = onChange
        view.setNeedsDisplay()
    }
    static func dismantleUIView(_ view: CustomTouchPadView, coordinator: ()) { view.releaseAll() }
}

final class CustomTouchPadView: UIView {
    var controls: [TouchControlButton] = []
    var opacityLevel: CGFloat = 0.75
    var editing = false
    var onButton: ((UInt16, Bool) -> Void)?
    var onAnalog: ((Float, Float) -> Void)?
    var onChange: (([TouchControlButton]) -> Void)?
    private var active: [ObjectIdentifier: UInt16] = [:]
    private var pressed = Set<UInt16>()
    private var movingTouch: ObjectIdentifier?
    private var movingID: String?
    private var analogOffset = CGPoint.zero

    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .clear; isOpaque = false; contentMode = .redraw }
    required init?(coder: NSCoder) { super.init(coder: coder); isMultipleTouchEnabled = true; backgroundColor = .clear; isOpaque = false }
    func releaseAll() { for id in pressed { onButton?(id, false) }; onAnalog?(0, 0); pressed.removeAll(); active.removeAll(); movingTouch = nil; movingID = nil }
    private func center(_ item: TouchControlButton) -> CGPoint { CGPoint(x: CGFloat(item.x) * bounds.width, y: CGFloat(item.y) * bounds.height) }
    private func radius(_ item: TouchControlButton) -> CGFloat { max(16, min(bounds.width, bounds.height) * CGFloat(item.size)) }
    private func hit(_ point: CGPoint) -> TouchControlButton? { controls.reversed().first { hypot(point.x-center($0).x, point.y-center($0).y) <= radius($0) * 1.3 } }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { hit(point) != nil }
    private func refreshPressed() { let next = Set(active.values.filter { $0 < 16 }); for id in pressed.subtracting(next) { onButton?(id, false) }; for id in next.subtracting(pressed) { onButton?(id, true) }; pressed = next }
    private func updateAnalog(_ touch: UITouch, item: TouchControlButton) {
        let point = touch.location(in: self)
        let c = center(item)
        let limit = max(18, radius(item) * 1.35)
        let dx = point.x - c.x, dy = point.y - c.y
        let distance = hypot(dx, dy)
        let factor = distance > limit ? limit / distance : 1
        analogOffset = CGPoint(x: dx * factor, y: dy * factor)
        onAnalog?(Float(analogOffset.x / limit), Float(-analogOffset.y / limit))
        setNeedsDisplay()
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { let key = ObjectIdentifier(touch); let point = touch.location(in: self);
            if let item = hit(point) {
                if editing { movingTouch = key; movingID = item.id }
                else { active[key] = item.buttonID; if item.buttonID == 16 { updateAnalog(touch, item: item) } }
            }
        }; refreshPressed()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { let key = ObjectIdentifier(touch); let point = touch.location(in: self)
            if editing, movingTouch == key, let id = movingID, let index = controls.firstIndex(where: { $0.id == id }) {
                controls[index].x = Double(max(0.03, min(0.97, point.x / max(bounds.width, 1))))
                controls[index].y = Double(max(0.05, min(0.95, point.y / max(bounds.height, 1))))
                onChange?(controls); setNeedsDisplay()
            } else if !editing {
                if active[key] == 16, let item = controls.first(where: { $0.buttonID == 16 }) { updateAnalog(touch, item: item) }
                else { active[key] = hit(point)?.buttonID; if hit(point) == nil { active.removeValue(forKey: key) } }
            }
        }; refreshPressed()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    private func finish(_ touches: Set<UITouch>) { for touch in touches { let key = ObjectIdentifier(touch); if active[key] == 16 { analogOffset = .zero; onAnalog?(0, 0) }; active.removeValue(forKey: key); if movingTouch == key { movingTouch = nil; movingID = nil } }; refreshPressed(); setNeedsDisplay() }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        for item in controls { let c = center(item); let r = radius(item); let box = CGRect(x:c.x-r,y:c.y-r,width:r*2,height:r*2)
            context.setFillColor(UIColor.white.withAlphaComponent((editing ? 0.27 : 0.16) * opacityLevel).cgColor); context.fillEllipse(in: box)
            if item.buttonID == 16 {
                let thumb = CGRect(x: c.x + analogOffset.x-r*0.42, y: c.y + analogOffset.y-r*0.42, width: r*0.84, height: r*0.84)
                context.setFillColor(UIColor.white.withAlphaComponent(0.32 * opacityLevel).cgColor)
                context.fillEllipse(in: thumb)
            }
            context.setStrokeColor(UIColor.white.withAlphaComponent((editing ? 0.95 : 0.48) * opacityLevel).cgColor); context.setLineWidth(editing ? 2 : 1); context.strokeEllipse(in: box)
            let attrs: [NSAttributedString.Key: Any] = [.font:UIFont.systemFont(ofSize:min(18,max(9,r*(item.label.count > 2 ? 0.42 : 0.82))),weight:.heavy),.foregroundColor:UIColor.white.withAlphaComponent(opacityLevel)]
            let size = (item.label as NSString).size(withAttributes:attrs); (item.label as NSString).draw(at:CGPoint(x:c.x-size.width/2,y:c.y-size.height/2),withAttributes:attrs)
        }
        if editing { let attrs: [NSAttributedString.Key: Any] = [.font:UIFont.systemFont(ofSize:10,weight:.bold),.foregroundColor:UIColor.white]; ("ПЕРЕТАСКИВАЙ КНОПКИ" as NSString).draw(at:CGPoint(x:12,y:12),withAttributes:attrs) }
    }
}
struct GameSettingsProfile: Codable {
    var controls: [TouchControlButton]
    var opacity: Double
    var buttonScale: Double
    var virtualPad: Bool
    var showFPS: Bool
    var showControls: Bool
    var performancePreset: String
    var internalResolution: String
    var frameSkip: String
    var textureFilter: String
    var textureScale: String
    var smart2DFiltering: Bool
    var vsync: Bool
    var threadedVideo: Bool
    var fastMemory: Bool
    var aspectRatio: String
    var displayFilter: String

    static func defaults(for system: String) -> GameSettingsProfile {
        GameSettingsProfile(
            controls: TouchControlButton.defaults(for: system),
            opacity: 0.75,
            buttonScale: 1.0,
            virtualPad: true,
            showFPS: true,
            showControls: true,
            performancePreset: "Баланс",
            internalResolution: "2x",
            frameSkip: "Выкл.",
            textureFilter: "Авто",
            textureScale: "Выкл.",
            smart2DFiltering: true,
            vsync: true,
            threadedVideo: true,
            fastMemory: true,
            aspectRatio: "Оригинал",
            displayFilter: "Пиксельная"
        )
    }

    private enum CodingKeys: String, CodingKey {
        case controls, opacity, buttonScale, virtualPad, showFPS, showControls
        case performancePreset, internalResolution, frameSkip, textureFilter, textureScale, smart2DFiltering, vsync, threadedVideo, fastMemory, aspectRatio, displayFilter
    }

    init(controls: [TouchControlButton], opacity: Double, buttonScale: Double,
         virtualPad: Bool, showFPS: Bool, showControls: Bool,
         performancePreset: String = "Баланс", internalResolution: String = "2x",
         frameSkip: String = "Выкл.", textureFilter: String = "Авто", textureScale: String = "Выкл.",
         smart2DFiltering: Bool = true, vsync: Bool = true, threadedVideo: Bool = true, fastMemory: Bool = true,
         aspectRatio: String = "Оригинал", displayFilter: String = "Пиксельная") {
        self.controls = controls
        self.opacity = opacity
        self.buttonScale = buttonScale
        self.virtualPad = virtualPad
        self.showFPS = showFPS
        self.showControls = showControls
        self.performancePreset = performancePreset
        self.internalResolution = internalResolution
        self.frameSkip = frameSkip
        self.textureFilter = textureFilter
        self.textureScale = textureScale
        self.smart2DFiltering = smart2DFiltering
        self.vsync = vsync
        self.threadedVideo = threadedVideo
        self.fastMemory = fastMemory
        self.aspectRatio = aspectRatio
        self.displayFilter = displayFilter
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        controls = try values.decodeIfPresent([TouchControlButton].self, forKey: .controls) ?? []
        opacity = try values.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.75
        buttonScale = try values.decodeIfPresent(Double.self, forKey: .buttonScale) ?? 1.0
        virtualPad = try values.decodeIfPresent(Bool.self, forKey: .virtualPad) ?? true
        showFPS = try values.decodeIfPresent(Bool.self, forKey: .showFPS) ?? true
        showControls = try values.decodeIfPresent(Bool.self, forKey: .showControls) ?? true
        performancePreset = try values.decodeIfPresent(String.self, forKey: .performancePreset) ?? "Баланс"
        internalResolution = try values.decodeIfPresent(String.self, forKey: .internalResolution) ?? "2x"
        frameSkip = try values.decodeIfPresent(String.self, forKey: .frameSkip) ?? "Выкл."
        textureFilter = try values.decodeIfPresent(String.self, forKey: .textureFilter) ?? "Авто"
        textureScale = try values.decodeIfPresent(String.self, forKey: .textureScale) ?? "Выкл."
        smart2DFiltering = try values.decodeIfPresent(Bool.self, forKey: .smart2DFiltering) ?? true
        vsync = try values.decodeIfPresent(Bool.self, forKey: .vsync) ?? true
        threadedVideo = try values.decodeIfPresent(Bool.self, forKey: .threadedVideo) ?? true
        fastMemory = try values.decodeIfPresent(Bool.self, forKey: .fastMemory) ?? true
        aspectRatio = try values.decodeIfPresent(String.self, forKey: .aspectRatio) ?? "Оригинал"
        displayFilter = try values.decodeIfPresent(String.self, forKey: .displayFilter) ?? "Пиксельная"
    }
}