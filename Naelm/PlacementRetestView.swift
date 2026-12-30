//
//  PlacementRetestView.swift
//  Naelm
//
//  주 1회 실력 재측정 테스트 뷰 (온보딩 배치 테스트 UI 재사용).
//

import SwiftUI
import SwiftData

struct PlacementRetestView: View {

    @Environment(AuthenticationManager.self) var authManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    var onCompleted: () -> Void = {}

    private enum RetestStep {
        case intro, test, result
    }

    @State private var step: RetestStep = .intro
    @State private var questions: [PlacementQuestion] = []
    @State private var answers: [(level: Int, correct: Bool)] = []
    @State private var currentIndex: Int = 0
    @State private var previousScore: Int = 0
    @State private var newLevel: Int = 1
    @State private var newScore: Int = 550
    @State private var timerRemaining: Double = 10.0
    @State private var timer: Timer? = nil

    var body: some View {
        ZStack {
            (colorScheme == .dark ? BrandTheme.backgroundGradientDark : BrandTheme.backgroundGradient)
                .ignoresSafeArea()

            switch step {
            case .intro:
                introView
            case .test:
                OnboardingPlacementTestView(
                    currentIndex: currentIndex,
                    questions: questions,
                    timerRemaining: timerRemaining,
                    onAnswer: { selected, question in
                        recordAnswer(selected: selected, question: question)
                    },
                    onStopTimer: { stopTimer() }
                )
            case .result:
                resultView
            }
        }
        .onAppear {
            loadPreviousScore()
        }
        .onDisappear {
            stopTimer()
        }
    }

    // MARK: - Intro

    private var introView: some View {
        VStack(spacing: 28) {
            Spacer()

            Image(systemName: "chart.line.uptrend.xyaxis.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(AppColor.primary)

            VStack(spacing: 10) {
                Text("실력 재측정 테스트")
                    .font(.pretendardBold(26))
                    .foregroundStyle(.primary)

                Text("총 20문항(문항당 10초)을 풀어 현재 토익 예상 점수를 다시 측정해요.")
                    .font(.pretendardMedium(15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            VStack(spacing: 8) {
                Text("현재 추정 점수: \(previousScore)점")
                    .font(.pretendardBold(16))
                    .foregroundStyle(AppColor.primary)
                Text("재측정은 일주일(7일)에 한 번만 가능해요.")
                    .font(.pretendard(13))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 18, scheme: colorScheme)
            .padding(.horizontal, 28)

            Spacer()

            VStack(spacing: 12) {
                Button {
                    startTest()
                } label: {
                    Text("테스트 시작")
                        .font(.pretendardBold(17))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(AppPalette.forest)
                        )
                }

                Button {
                    dismiss()
                } label: {
                    Text("취소")
                        .font(.pretendardMedium(15))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 32)
        }
    }

    // MARK: - Result

    private var resultView: some View {
        let diff = newScore - previousScore
        return VStack(spacing: 28) {
            Spacer()

            Image(systemName: diff >= 0 ? "sparkles" : "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(diff >= 0 ? AppPalette.gold : AppColor.primary)

            VStack(spacing: 8) {
                Text("재측정 완료!")
                    .font(.pretendardBold(26))
                Text("측정된 실력이 프로필과 문제 난이도에 반영되었어요.")
                    .font(.pretendardMedium(14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 20) {
                VStack(spacing: 6) {
                    Text("이전 점수")
                        .font(.pretendard(12))
                        .foregroundStyle(.secondary)
                    Text("\(previousScore)점")
                        .font(.pretendardBold(22))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                Image(systemName: "arrow.right")
                    .font(.title3.bold())
                    .foregroundStyle(AppColor.primary)

                VStack(spacing: 6) {
                    Text("새 예상 점수")
                        .font(.pretendard(12))
                        .foregroundStyle(.secondary)
                    Text("\(newScore)점")
                        .font(.pretendardBold(26))
                        .foregroundStyle(AppColor.primary)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(20)
            .glassCard(cornerRadius: 20, scheme: colorScheme)
            .padding(.horizontal, 24)

            if diff != 0 {
                Text(diff > 0 ? "+\(diff)점 상승!" : "\(diff)점 조정됨")
                    .font(.pretendardBold(16))
                    .foregroundStyle(diff > 0 ? AppColor.primary : AppPalette.warning)
            }

            Spacer()

            Button {
                onCompleted()
                dismiss()
            } label: {
                Text("완료")
                    .font(.pretendardBold(17))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(AppPalette.forest)
                    )
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 32)
        }
    }

    // MARK: - Logic

    private func loadPreviousScore() {
        guard let userID = authManager.userID else { return }
        let pred = #Predicate<UserProfile> { $0.userID == userID }
        if let profile = try? modelContext.fetch(FetchDescriptor<UserProfile>(predicate: pred)).first {
            previousScore = profile.estimatedScore
        }
    }

    private func startTest() {
        let vocabs = (try? modelContext.fetch(FetchDescriptor<Vocabulary>(sortBy: [SortDescriptor(\.frequencyLevel)]))) ?? []
        let grammars = (try? modelContext.fetch(FetchDescriptor<Grammar>(sortBy: [SortDescriptor(\.difficultyLevel)]))) ?? []
        questions = PlacementTestService.generateQuestions(vocabList: vocabs, grammarList: grammars)
        guard !questions.isEmpty else {
            dismiss()
            return
        }
        answers = []
        currentIndex = 0
        withAnimation { step = .test }
        startTimer()
    }

    private func recordAnswer(selected: String?, question: PlacementQuestion) {
        stopTimer()
        let isCorrect = selected == question.correctAnswer
        answers.append((level: question.difficulty, correct: isCorrect))
        if isCorrect { HapticManager.shared.playCorrect() }
        else { HapticManager.shared.playIncorrect() }

        if currentIndex + 1 >= questions.count {
            finishTest()
        } else {
            currentIndex += 1
            startTimer()
        }
    }

    private func finishTest() {
        stopTimer()
        newLevel = PlacementTestService.calculateLevel(answers: answers)
        newScore = GamificationService.defaultScore(forLevel: newLevel)

        if let userID = authManager.userID {
            let pred = #Predicate<UserProfile> { $0.userID == userID }
            if let profile = try? modelContext.fetch(FetchDescriptor<UserProfile>(predicate: pred)).first {
                profile.estimatedLevel = newLevel
                profile.estimatedScore = newScore
                profile.hasCompletedPlacementTest = true
                profile.lastPlacementTestAt = Date()

                let gap = max(0, profile.targetScore - newLevel * 100 - 400)
                profile.dailyVocabGoal = min(40, max(10, 15 + gap / 50))
                profile.dailyGrammarGoal = min(20, max(5, 8 + gap / 80))

                try? modelContext.save()
                if !userID.hasPrefix("guest_") && !userID.hasPrefix("dev_user_") {
                    FriendSyncService.shared.syncPublicProfileIfNeeded(userID: userID, context: modelContext)
                }
            }
        }

        HapticManager.shared.playCelebration()
        withAnimation { step = .result }
    }

    private func startTimer() {
        stopTimer()
        timerRemaining = 10.0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                timerRemaining = max(0, timerRemaining - 0.1)
                if timerRemaining <= 0 {
                    stopTimer()
                    if currentIndex < questions.count {
                        recordAnswer(selected: nil, question: questions[currentIndex])
                    }
                }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
