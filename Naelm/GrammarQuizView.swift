//
//  GrammarQuizView.swift
//  Naelm
//
//  Created by 김동진 on 4/4/26.
//
//  문법 퀴즈 화면 — Duolingo 스타일 빈칸 채우기.
//  ──────────────────────────────────────────────
//  구성:
//    • 상단 진행 바
//    • 문제 문장 (빈칸 ___ 하이라이트)
//    • 4지선다 보기 버튼
//    • 정답/오답 피드백 + 해설 Bottom Sheet
//    • 퀴즈 완료 결과 화면
//  ──────────────────────────────────────────────

import SwiftUI
import SwiftData

// MARK: - GrammarQuizView

struct GrammarQuizView: View {

    @Environment(AuthenticationManager.self) var authManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: QuizViewModel
    @State private var sessionManager: LearningSessionManager
    @State private var grammarTimerRemaining: Double = 15.0
    @State private var grammarTimerRunning: Bool = false
    @State private var grammarTimer: Timer? = nil
    @State private var targetScore: Int = 700
    @State private var speedFeedback: String? = nil
    @State private var speedFeedbackTask: Task<Void, Never>? = nil
    @State private var showLeaveAlert = false
    @State private var timerEnabled: Bool = true
    @State private var grammarTimerDurationOverride: Double = 15.0
    @State private var lessonResult: LessonResult? = nil
    @State private var showLessonComplete = false
    // 정답/오답 애니메이션
    @State private var answerBounceScale: CGFloat = 1.0
    @State private var answerShakeOffset: CGFloat = 0
    @State private var feedbackVisible: Bool = false

    init() {
        let sm = LearningSessionManager()
        _sessionManager = State(initialValue: sm)
        _viewModel = State(initialValue: QuizViewModel(sessionManager: sm))
    }

    private var grammarTimerDuration: Double { max(1, grammarTimerDurationOverride) }

    var isGrammarSessionActive: Bool {
        !viewModel.questions.isEmpty && !viewModel.isQuizComplete && !viewModel.isLoading
    }

    var body: some View {
        ZStack {
            (colorScheme == .dark ? BrandTheme.backgroundGradientDark : BrandTheme.backgroundGradient)
                .ignoresSafeArea()

            if viewModel.isLoading {
                ProgressView("퀴즈 준비 중...")
            } else if showLessonComplete, let result = lessonResult {
                LessonCompleteView(result: result) {
                    dismiss()
                }
            } else if viewModel.isQuizComplete {
                Color.clear
            } else if viewModel.questions.isEmpty {
                GrammarQuizEmptyStateView(onReload: loadQuiz)
            } else if let question = viewModel.currentQuestion {
                quizContentView(question: question)
            }

            // 속도 피드백 토스트
            if let feedback = speedFeedback {
                VStack {
                    Text(feedback)
                        .font(.pretendardBold(15))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Capsule().fill(AppColor.primary.opacity(0.9)))
                    Spacer()
                }
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(100)
            }
        }
        .onChange(of: viewModel.isQuizComplete) { _, complete in
            if complete && !showLessonComplete {
                buildAndShowResult()
            }
        }
        .navigationTitle("문법 퀴즈")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isGrammarSessionActive || viewModel.isQuizComplete || showLessonComplete)
        .toolbar(showLessonComplete || viewModel.isQuizComplete ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if isGrammarSessionActive {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showLeaveAlert = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("나가기")
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .toolbar(isGrammarSessionActive || viewModel.isQuizComplete || showLessonComplete ? .hidden : .visible, for: .tabBar)
        .sheet(isPresented: $viewModel.showExplanation) {
            if let question = viewModel.currentQuestion {
                GrammarQuizExplanationSheet(
                    question: question,
                    isCorrect: viewModel.selectedAnswer == question.correctAnswer,
                    onClose: { viewModel.showExplanation = false }
                )
            }
        }
        .onAppear {
            if viewModel.questions.isEmpty && !viewModel.isQuizComplete {
                loadQuiz()
            }
        }
        .onDisappear {
            stopGrammarTimer()
            speedFeedbackTask?.cancel()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                grammarTimerRunning = false
            } else if isGrammarSessionActive && !showLeaveAlert && !viewModel.isAnswerRevealed && timerEnabled {
                grammarTimerRunning = true
            }
        }
        .onChange(of: showLeaveAlert) { _, isShowing in
            if isShowing {
                grammarTimerRunning = false
            } else if isGrammarSessionActive && !viewModel.isAnswerRevealed && timerEnabled {
                grammarTimerRunning = true
            }
        }
        .alert("문법 퀴즈를 종료할까요?", isPresented: $showLeaveAlert) {
            Button("계속 학습", role: .cancel) {}
            Button("나가기", role: .destructive) { dismiss() }
        } message: {
            Text("지금까지 푼 문제는 저장되지 않습니다.")
        }
        .onChange(of: viewModel.currentIndex) { _, _ in
            resetGrammarTimer()
            answerBounceScale = 1.0
            answerShakeOffset = 0
            feedbackVisible = false
        }
        .onChange(of: viewModel.isQuizComplete) { _, complete in
            if complete {
                stopGrammarTimer()
                grammarTimerRemaining = 0
            }
        }
        .onChange(of: viewModel.isAnswerRevealed) { _, revealed in
            if revealed {
                grammarTimerRunning = false
                let isCorrect = viewModel.selectedAnswer == viewModel.currentQuestion?.correctAnswer
                if isCorrect {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.4)) {
                        answerBounceScale = 1.12
                    }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.5).delay(0.15)) {
                        answerBounceScale = 1.0
                    }
                    if timerEnabled { showGrammarSpeedFeedback() }
                } else {
                    withAnimation(.default) {
                        answerShakeOffset = 10
                    }
                    withAnimation(.interpolatingSpring(stiffness: 600, damping: 10).delay(0.05)) {
                        answerShakeOffset = -10
                    }
                    withAnimation(.interpolatingSpring(stiffness: 600, damping: 10).delay(0.15)) {
                        answerShakeOffset = 8
                    }
                    withAnimation(.interpolatingSpring(stiffness: 600, damping: 12).delay(0.25)) {
                        answerShakeOffset = 0
                    }
                }
                withAnimation(.easeOut(duration: 0.3)) {
                    feedbackVisible = true
                }
            } else {
                feedbackVisible = false
            }
        }
    }

    // MARK: - Quiz Content

    @ViewBuilder
    private func quizContentView(question: QuizQuestion) -> some View {
        GrammarQuizContentView(
            question: question,
            currentIndex: viewModel.currentIndex,
            totalCount: viewModel.questions.count,
            timerEnabled: timerEnabled,
            timerRemaining: grammarTimerRemaining,
            timerDuration: grammarTimerDuration,
            timerColor: grammarTimerColor,
            isAnswerRevealed: viewModel.isAnswerRevealed,
            selectedAnswer: viewModel.selectedAnswer,
            answerBounceScale: answerBounceScale,
            answerShakeOffset: answerShakeOffset,
            feedbackVisible: feedbackVisible,
            onSelectAnswer: { option in
                viewModel.selectAnswer(option, context: modelContext)
            },
            onSkipDontKnow: {
                viewModel.skipAsDontKnow(context: modelContext)
            },
            onShowExplanation: {
                viewModel.showExplanation = true
            },
            onNext: {
                viewModel.moveToNext(context: modelContext)
            }
        )
    }

    private var grammarTimerColor: Color {
        let ratio = grammarTimerRemaining / grammarTimerDuration
        if ratio > 0.66 { return AppPalette.mint }
        if ratio > 0.33 { return AppPalette.warning }
        return AppPalette.error
    }

    private func startGrammarTimer() {
        guard timerEnabled, !viewModel.questions.isEmpty else { return }
        grammarTimerRemaining = grammarTimerDuration
        grammarTimerRunning = true
        grammarTimer?.invalidate()
        grammarTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                guard grammarTimerRunning else { return }
                grammarTimerRemaining -= 0.1
                if grammarTimerRemaining <= 0 {
                    grammarTimerRunning = false
                    if !viewModel.isAnswerRevealed && timerEnabled {
                        viewModel.skipAsTimeout(context: modelContext)
                    }
                }
            }
        }
    }

    private func resetGrammarTimer() {
        guard timerEnabled else { return }
        grammarTimerRemaining = grammarTimerDuration
        grammarTimerRunning = true
        if grammarTimer == nil || !(grammarTimer?.isValid ?? false) {
            startGrammarTimer()
        }
    }

    private func stopGrammarTimer() {
        grammarTimerRunning = false
        grammarTimer?.invalidate()
        grammarTimer = nil
    }

    // MARK: - Quiz Complete

    private func buildAndShowResult() {
        guard let userID = authManager.userID else { dismiss(); return }
        let xp = sessionManager.stats.xpEarned
        let scoreDelta = viewModel.lastScoreDelta
        let streak = GamificationService.currentStreak(userID: userID, context: modelContext)
        let activity = GamificationService.todayActivity(userID: userID, context: modelContext)
        let totalTodayItems = (activity?.wordsStudied ?? 0) + (activity?.grammarStudied ?? 0)
        let isFirst = totalTodayItems <= viewModel.questions.count
        let profilePredicate = #Predicate<UserProfile> { $0.userID == userID }
        let updatedScore = (try? modelContext.fetch(FetchDescriptor<UserProfile>(predicate: profilePredicate)).first?.estimatedScore) ?? 0
        lessonResult = LessonResult(
            xpEarned: xp,
            isFirstStudyToday: isFirst,
            streakDays: streak,
            sessionLabel: "문법 퀴즈",
            scoreDelta: scoreDelta,
            updatedEstimatedScore: updatedScore
        )
        showLessonComplete = true
    }

    // MARK: - Helpers

    private func loadQuiz() {
        guard let userID = authManager.userID else { return }
        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        var remainingGoal: Int? = nil
        if let p = try? modelContext.fetch(descriptor).first {
            targetScore = p.targetScore
            timerEnabled = p.timerEnabled
            grammarTimerDurationOverride = Double(p.grammarTimerSeconds)
            let todayCount = GamificationService.todayActivity(userID: userID, context: modelContext)?.grammarStudied ?? 0
            remainingGoal = max(1, p.dailyGrammarGoal - todayCount)
        }
        viewModel.loadQuiz(userID: userID, context: modelContext, targetScore: targetScore, questionCount: remainingGoal)
        startGrammarTimer()
    }

    private func showGrammarSpeedFeedback() {
        let elapsed = grammarTimerDuration - grammarTimerRemaining
        let ratio = elapsed / grammarTimerDuration
        let msg: String
        if ratio <= 0.4 { msg = "빠르네요!" }
        else if ratio <= 0.7 { msg = "적절해요." }
        else { msg = "느리네요." }

        speedFeedbackTask?.cancel()
        withAnimation(.easeInOut(duration: 0.25)) { speedFeedback = msg }
        speedFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { speedFeedback = nil }
        }
    }
}

