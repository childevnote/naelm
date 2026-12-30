//
//  GrammarQuizExplanationSheet.swift
//  Naelm
//

import SwiftUI

struct GrammarQuizExplanationSheet: View {
    let question: QuizQuestion
    let isCorrect: Bool
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(question.grammar.title)
                        .font(.pretendardBold(22))

                    Text(question.grammar.explanation)
                        .font(.body)
                        .foregroundStyle(.primary)

                    Divider()

                    if !question.grammar.correctExample.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("올바른 예문", systemImage: "checkmark.circle")
                                .font(.pretendardSemiBold(15))
                                .foregroundStyle(AppPalette.success)
                            Text(question.grammar.correctExample)
                                .font(.body)
                                .italic()
                        }
                    }

                    if !question.incorrectExample.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("오답 예문", systemImage: "xmark.circle")
                                .font(.pretendardSemiBold(15))
                                .foregroundStyle(AppPalette.error)
                            Text(question.incorrectExample)
                                .font(.body)
                                .italic()
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !question.tip.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("학습 팁", systemImage: "lightbulb.fill")
                                .font(.pretendardSemiBold(15))
                                .foregroundStyle(AppPalette.warning)
                            Text(question.tip)
                                .font(.body)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(AppPalette.warning.opacity(0.10))
                        )
                    }
                }
                .padding(24)
            }
            .navigationTitle("해설")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") {
                        onClose()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
