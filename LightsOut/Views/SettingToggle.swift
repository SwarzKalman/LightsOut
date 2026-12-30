//
//  SettingToggle.swift
//  LightsOut

import SwiftUI

struct SettingToggle: View {
    let title: String
    let subtitle: String
    let icon: String
    let iconWhenOn: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isOn ? iconWhenOn : icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(isOn ? Color("AppGreen") : .gray)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.gray)
            }

            Spacer()

            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color("AppGreen"))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color("TileBackground"))
                .shadow(color: Color.black.opacity(0.15), radius: 6, x: 0, y: 3)
        )
        .padding(.horizontal)
    }
}
