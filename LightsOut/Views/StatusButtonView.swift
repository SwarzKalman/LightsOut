import SwiftUI

struct StatusButton: View {
    @ObservedObject var display: DisplayInfo
    @EnvironmentObject var viewModel: DisplaysViewModel
    @EnvironmentObject var errorHandler: ErrorHandler
    
    @State private var isAnimating = false
    private var statusText: String {
        switch display.state {
        case .blackedOut:
            return "Blacked out"
        case .mirrored:
            return "Mirrored"
        case .disconnected:
            return "Disabled"
        case .active:
            return "Active"
        case .pending:
            return "Pending"
        }
    }
    
    /// The last display that is on cannot be turned off while the protection is enabled.
    private var isLocked: Bool {
        (display.state == .active || display.state == .mirrored) && !viewModel.canTurnOff(display)
    }
    
    private var helpText: String {
        if isLocked { return "This is the last display that is on. Turn off \"Keep one display on\" to disable it." }
        guard display.state.isOn else { return "" }
        if viewModel.alwaysBlackOut { return "Click to black out" }
        return viewModel.turnOffMethod(for: display) == .blackOut
            ? "Click to black out, hold Shift to disconnect"
            : "Click to disconnect, hold Shift to black out"
    }
    
    private var statusColor: Color {
        if isLocked { return .gray }
        switch display.state {
        case .blackedOut:
            return Color("AppRed-Bright")
        case .disconnected:
            return Color("AppRed")
        case .active, .mirrored:
            return Color("AppGreen")
        case .pending:
            return Color("AppBlue")
        }
    }
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(statusColor)
                .frame(width: 90, height: 32)

            if display.state == .pending {
                Text("Pending")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(isAnimating ? .white : .gray)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                            isAnimating.toggle()
                        }
                    }
            } else {
                HStack(spacing: 4) {
                    if isLocked {
                        Image(systemName: "lock.fill")
                    }
                    Text(statusText)
                }
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            }
        }
        .help(helpText)
        .onTapGesture {
            if display.state == .pending { return }

            // Check if the Shift key is pressed
            handleTap(isShiftPressed: NSEvent.modifierFlags.contains(.shift))
        }
    }

    private func handleTap(isShiftPressed: Bool) {
        do {
            if display.state.isOff() {
                try viewModel.turnOnDisplay(display: display)
            } else {
                try viewModel.turnOff(display, viewModel.turnOffMethod(for: display, isShiftPressed: isShiftPressed))
            }
        } catch let error {
            // Only a disconnected display can be gone for good without the system telling us.
            let forget = display.state == .disconnected ? { viewModel.forgetDisplay(display) } : nil
            errorHandler.handle(error: error, removeFromList: forget, postaction: { viewModel.fetchDisplays() })
        }
    }
}
