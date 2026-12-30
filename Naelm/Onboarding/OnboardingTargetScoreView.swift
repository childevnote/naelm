//
//  OnboardingTargetScoreView.swift
//  Naelm
//

import SwiftUI

struct OnboardingTargetScoreView: View {
    @Binding var selectedTarget: Int
    let onNext: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 32)
                Image(systemName: "target")
                    .font(.system(size: 64))
                    .foregroundStyle(AppColor.primary)

                Text("목표 TOEIC 점수를 선택해주세요")
                    .font(.pretendardBold(22))
                    .multilineTextAlignment(.center)

                Text("선택한 점수에 맞는 단어와 문법을 추천해 드립니다")
                    .font(.pretendardMedium(15)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 12) {
                    ForEach([600, 700, 800, 900], id: \.self) { score in
                        Button {
                            selectedTarget = score
                            HapticManager.shared.playTap()
                        } label: {
                            HStack {
                                Text("\(score)점 이상")
                                    .font(.pretendardSemiBold(17))
                                Spacer()
                                if selectedTarget == score {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppColor.primary)
                                }
                            }
                            .padding(16)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(selectedTarget == score ? AppColor.primary.opacity(0.14) : Color(.secondarySystemBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(selectedTarget == score ? AppColor.primary : .clear, lineWidth: 2)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)

                Spacer(minLength: 24)

                Button {
                    onNext()
                } label: {
                    Text("다음")
                        .font(.pretendardSemiBold(17)).frame(maxWidth: 280)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.forest)

                Spacer().frame(height: 32)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
    }
}
