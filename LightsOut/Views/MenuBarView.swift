//
//  MenuBarView.swift
//  BlackoutTest

import SwiftUI
import LaunchAtLogin

struct MenuBarView: View {
    @EnvironmentObject var viewModel: DisplaysViewModel
    @State private var isLoading: Bool = false
    @State private var isSpinning: Bool = false
    @State private var cachedHeight: CGFloat = 200
    @State private var cachedWidth: CGFloat = 200
    @AppStorage("ShowStartupPrompt") private var showStartupPrompt: Bool = true
    
    var body: some View {
        ZStack {
            if isLoading {
                LoadingView(cachedHeight: $cachedHeight, cachedWidth: $cachedWidth, isSpinning: $isSpinning)
            } else {
                ContentView(isLoading: $isLoading)
                    .environmentObject(viewModel)
                    .background(
                        GeometryReader { geometry in
                            Color("Background")
                                .onAppear {
                                    cachedHeight = geometry.size.height
                                    cachedWidth = geometry.size.width
                                }
                        }
                    )
                    .cornerRadius(8)
            }
            // Custom Alert Overlay
            if showStartupPrompt {
                CustomUserPrompt(
                    title: "Enable Launch at Login",
                    message: "Would you like this app to launch automatically when you log in?",
                    primaryButton: ("Yes", {
                        showStartupPrompt = false
                        LaunchAtLogin.isEnabled = true
                    }),
                    secondaryButton: ("No", {
                        showStartupPrompt = false
                        LaunchAtLogin.isEnabled = false
                    })
                )
            }
        }
        
        .animation(.snappy, value: isLoading)
    }
}

struct ContentView: View {
    @EnvironmentObject var viewModel: DisplaysViewModel
    @Binding var isLoading: Bool
    @State private var isShiftPressed = false

    var body: some View {
        VStack(spacing: 16) {
            // Header Section
            MenuBarHeader(isLoading: $isLoading)
                .frame(maxWidth: .infinity, alignment: .leading) // Ensure full width

            // Display List Section
            DisplayListView()
                .frame(maxWidth: .infinity) // Make sure it fills the available space

            // Settings Section
            SettingToggle(
                title: "Keep one display on",
                subtitle: "Prevents turning off all displays",
                icon: "lock.shield",
                iconWhenOn: "lock.shield.fill",
                isOn: $viewModel.keepOneDisplayOn
            )
            SettingToggle(
                title: "Built-in off on reconnect",
                subtitle: "If it was only turned on by unplugging",
                icon: "laptopcomputer",
                iconWhenOn: "laptopcomputer.slash",
                isOn: $viewModel.turnOffBuiltInOnReconnect
            )
            SettingToggle(
                title: "Always black out",
                subtitle: "Darken instead of disconnecting",
                icon: "moon",
                iconWhenOn: "moon.fill",
                isOn: $viewModel.alwaysBlackOut
            )
            SettingToggle(
                title: "Remember displays that are off",
                subtitle: "Turns them off again when the app starts",
                icon: "clock.arrow.circlepath",
                iconWhenOn: "clock.arrow.circlepath",
                isOn: $viewModel.rememberTurnedOff
            )

            // Footer Section
            VStack(spacing: 0) {
                Text("Screens black? Press ⌃⌥⌘L, twice if needed")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.gray)
                FooterText(isShiftPressed: $isShiftPressed)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(width: 380)
    }
}

struct FooterText: View {
    @EnvironmentObject var viewModel: DisplaysViewModel
    @Binding var isShiftPressed: Bool
    @State private var eventMonitor: Any?
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 4) {
            if !viewModel.alwaysBlackOut {
                Text("Hold")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.gray)

                Text("Shift")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isShiftPressed ? Color("AppBlue") : Color.clear)
                    )
            }

            Text(viewModel.alwaysBlackOut ? "Displays are blacked out, not disconnected " : "to black out instead ")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color.gray)

            Button(action: {
                if let url = URL(string: "https://alonx2.github.io/LightsOut/docs/disable-methods.html") {
                    openURL(url)
                }
            }) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.gray)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onAppear {
            // Add the event monitor each time the view appears
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                isShiftPressed = event.modifierFlags.contains(.shift)
                return event // Return the event to continue its propagation
            }
        }
        .onDisappear {
            // Remove the event monitor when the view disappears
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
                eventMonitor = nil
            }
        }
    }
}
