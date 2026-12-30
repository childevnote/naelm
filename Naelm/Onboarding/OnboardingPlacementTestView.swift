//
//  OnboardingPlacementTestView.swift
//  Naelm
//

import SwiftUI

struct OnboardingPlacementTestView: View {
    let currentIndex: Int
    let questions: [PlacementQuestion]
    let timerRemaining: Double
    let onAnswer: (String?, PlacementQuestion) -> Void
    let onStopTimer: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ProgressView(value: Double(currentIndex), total: Double(max(1, questions.count)))
                    .tint(AppColor.primary)
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                HStack {
                    Text("\(questions.isEmpty ? 0 : currentIndex + 1) / \(questions.count)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if currentIndex < questions.count {
                        let lvl = questions[currentIndex].difficulty
                        let scoreLbl = TOEICScoreRange.from(frequencyLevel: lvl).shortLabel
                        Text("\(scoreLbl)++")
                            .font(.pretendardBold(11))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(AppColor.primary.opacity(0.16)))
                    }
                }
                .padding(.horizontal, 24)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.2)).frame(height: 5)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(timerRemaining > 5 ? BrandTheme.knewIt : timerRemaining > 3 ? AppPalette.warning : AppPalette.error)
                            .frame(width: geo.size.width * max(0, min(1, timerRemaining / 10.0)), height: 5)
                            .animation(.linear(duration: 0.1), value: timerRemaining)
                    }
                }
                .frame(height: 5)
                .padding(.horizontal, 24)

                if currentIndex < questions.count {
                    let q = questions[currentIndex]

                    VStack(spacing: 16) {
                        Text(q.type == .vocabulary ? "단어" : "문법")
                            .font(.captionBold)
                            .foregroundStyle(AppColor.primary)

                        Text(q.question)
                            .font(.pretendardSemiBold(20))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)

                        VStack(spacing: 10) {
                            ForEach(q.options, id: \.self) { option in
                                Button {
                                    onAnswer(option, q)
                                } label: {
                                    Text(option)
                                        .font(.body)
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 14)
                                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
                                }
                                .buttonStyle(.plain)
                            }

                            Button {
                                onAnswer(nil, q)
                            } label: {
                                Text("모르겠다")
                                    .font(.body).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .contentShape(Rectangle())
                                    .background(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.3), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 24)
                    }
                    .padding(.top, 8)
                }

                Spacer(minLength: 24)
            }
        }
        .onDisappear { onStopTimer() }
    }
}
