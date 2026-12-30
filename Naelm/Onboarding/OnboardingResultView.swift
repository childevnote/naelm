//
//  OnboardingResultView.swift
//  Naelm
//

import SwiftUI

struct OnboardingResultView: View {
    let placementAnswers: [(level: Int, correct: Bool)]
    let estimatedLevel: Int
    let selectedTarget: Int
    let onConfirm: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 32)

                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 64))
                    .foregroundStyle(AppColor.primary)

                Text("수준 파악 완료!")
                    .font(.pretendardBold(26))

                let correctCount = placementAnswers.filter(\.correct).count
                let total = placementAnswers.count

                Text("\(total)문제 중 \(correctCount)문제 정답")
                    .font(.pretendardSemiBold(17)).foregroundStyle(.secondary)

                VStack(spacing: 8) {
                    ForEach([1, 2, 3, 4], id: \.self) { lvl in
                        let lvlAnswers = placementAnswers.filter { $0.level == lvl }
                        let lvlTotal = max(1, lvlAnswers.count)
                        let lvlCorrect = lvlAnswers.filter(\.correct).count
                        let scoreLbl = TOEICScoreRange(rawValue: lvl)?.label ?? ""
                        HStack {
                            Text(scoreLbl).font(.caption).frame(width: 60, alignment: .leading)
                            ProgressView(value: Double(lvlCorrect), total: Double(lvlTotal))
                                .tint(lvlCorrect >= 3 ? BrandTheme.knewIt : AppPalette.warning)
                            Text("\(lvlCorrect)/\(lvlAnswers.count)").font(.captionBold).frame(width: 34)
                        }
                    }
                }
                .padding(.horizontal, 24)

                let levelRange = TOEICScoreRange.fromEstimatedLevel(estimatedLevel)
                Text("추정 수준: \(levelRange.label)")
                    .font(.pretendardBold(22))
                    .foregroundStyle(AppColor.primary)

                Text("목표: \(selectedTarget)점")
                    .font(.subheadline).foregroundStyle(.secondary)

                Spacer(minLength: 24)

                Button {
                    onConfirm()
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
