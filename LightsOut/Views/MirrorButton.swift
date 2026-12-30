//
//  MirrorButton.swift
//  LightsOut

import SwiftUI

/// Shows the picture of the built-in (or primary) display on this one, or stops showing it.
struct MirrorButton: View {
    @ObservedObject var display: DisplayInfo
    @EnvironmentObject var viewModel: DisplaysViewModel
    @EnvironmentObject var errorHandler: ErrorHandler

    private var isMirrored: Bool { display.state == .mirrored }

    var body: some View {
        if isMirrored {
            button(help: "Use as a separate display")
        } else if display.state == .active, let source = viewModel.mirroringSource(for: display) {
            button(help: "Show the picture of \(source.name) here")
        }
    }

    private func button(help: String) -> some View {
        Button(action: toggle) {
            Image(systemName: isMirrored ? "rectangle.fill.on.rectangle.fill" : "rectangle.on.rectangle")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(isMirrored ? Color("AppGreen") : .gray)
                .frame(width: 30, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func toggle() {
        do {
            if isMirrored {
                try viewModel.stopMirroring(display)
            } else {
                try viewModel.startMirroring(display)
            }
        } catch let error {
            errorHandler.handle(error: error, postaction: { viewModel.fetchDisplays() })
        }
    }
}
