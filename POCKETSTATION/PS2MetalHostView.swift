// SPDX-License-Identifier: GPL-3.0-or-later
// SwiftUI-owned Metal render surface for the future native PS2 runtime.
import SwiftUI
import UIKit

struct PS2MetalHostView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        guard let rawView = ps2_metal_host_create_view() else {
            return UIView(frame: .zero)
        }

        let view = Unmanaged<UIView>.fromOpaque(rawView).takeRetainedValue()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.layer.backgroundColor = UIColor.clear.cgColor
        _ = ps2_metal_host_set_render_view(
            Unmanaged.passUnretained(view).toOpaque()
        )
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        _ = ps2_metal_host_set_render_view(
            Unmanaged.passUnretained(uiView).toOpaque()
        )
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        ps2_metal_host_clear_render_view()
    }
}
