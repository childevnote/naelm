//
//  OnboardingView.swift
//  Naelm
//
//  온보딩 플로우: 목표 점수 선택 → 수준 파악 테스트 → 완료
//

import SwiftUI
import SwiftData

// MARK: - Onboarding Flow

struct OnboardingView: View {
    @Environment(AuthenticationManager.self) var authManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme

    /// 온보딩 완료 시 RootView에 알림
    var onComplete: () -> Void = {}

    @State private var step: OnboardingStep = .targetScore
    @State private var selectedTarget: Int = 700
    @State private var placementAnswers: [(level: Int, correct: Bool)] = []
    @State private var currentQ: Int = 0
    @State private var placementQuestions: [PlacementQuestion] = []
    @State private var estimatedLevel: Int = 0
    @State private var savedNickname: String = ""

    // 타이머
    @State private var timerRemaining: Double = 10.0
    @State private var timerRunning: Bool = false
    @State private var timer: Timer? = nil

    enum OnboardingStep {
        case targetScore, placementIntro, placementTest, result, nickname, welcome
    }

    var body: some View {
        ZStack {
            (colorScheme == .dark ? BrandTheme.backgroundGradientDark : BrandTheme.backgroundGradient)
                .ignoresSafeArea()

            switch step {
            case .targetScore:
                OnboardingTargetScoreView(selectedTarget: $selectedTarget) {
                    step = .placementIntro
                }
            case .placementIntro:
                OnboardingPlacementIntroView(
                    onStartTest: {
                        loadPlacementQuestions()
                        if placementQuestions.isEmpty {
                            estimatedLevel = 2
                            saveResultAndGoToNickname(completedPlacementTest: false)
                        } else {
                            step = .placementTest
                            startTimer()
                        }
                    },
                    onSkip: {
                        estimatedLevel = 2
                        saveResultAndGoToNickname(completedPlacementTest: false)
                    }
                )
            case .placementTest:
                OnboardingPlacementTestView(
                    currentIndex: currentQ,
                    questions: placementQuestions,
                    timerRemaining: timerRemaining,
                    onAnswer: { option, question in
                        answerQuestion(option: option, question: question)
                    },
                    onStopTimer: {
                        stopTimer()
                    }
                )
            case .result:
                OnboardingResultView(
                    placementAnswers: placementAnswers,
                    estimatedLevel: estimatedLevel,
                    selectedTarget: selectedTarget,
                    onConfirm: {
                        saveResultAndGoToNickname(completedPlacementTest: true)
                    }
                )
            case .nickname:
                NicknameSetupView(showSkip: false) { savedName in
                    // 닉네임 저장 후 환영 화면으로
                    finishOnboardingStep(level: estimatedLevel, savedNickname: savedName)
                }
                .environment(authManager)
            case .welcome:
                OnboardingWelcomeView(nickname: savedNickname) {
                    onComplete()
                }
            }
        }
    }

    // MARK: - Timer

    // ARCH FIX: Timer uses Task @MainActor for safe struct state mutation
    private func startTimer() {
        timerRemaining = 10.0
        timerRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                guard timerRunning else { return }
                timerRemaining -= 0.1
                if timerRemaining <= 0 {
                    if currentQ < placementQuestions.count {
                        let q = placementQuestions[currentQ]
                        placementAnswers.append((level: q.difficulty, correct: false))
                        HapticManager.shared.playIncorrect()
                        moveToNextQuestion()
                    }
                }
            }
        }
    }

    private func resetTimer() {
        timerRemaining = 10.0
    }

    private func stopTimer() {
        timerRunning = false
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Answer Logic

    private func answerQuestion(option: String?, question: PlacementQuestion) {
        let correct: Bool
        if let opt = option {
            correct = opt == question.correctAnswer
        } else {
            correct = false // "모르겠다" → 오답
        }

        placementAnswers.append((level: question.difficulty, correct: correct))

        if correct { HapticManager.shared.playCorrect() }
        else { HapticManager.shared.playIncorrect() }

        moveToNextQuestion()
    }

    private func moveToNextQuestion() {
        if currentQ + 1 >= placementQuestions.count {
            stopTimer()
            calculateLevel()
            step = .result
        } else {
            withAnimation { currentQ += 1 }
            resetTimer()
        }
    }

    // MARK: - Question Loading

    private func loadPlacementQuestions() {
        let vocabs = fetchAllVocab()
        let grammars = fetchAllGrammar()
        placementQuestions = PlacementTestService.generateQuestions(vocabList: vocabs, grammarList: grammars)
        currentQ = 0
        placementAnswers = []
    }

    private func fetchAllVocab() -> [Vocabulary] {
        let descriptor = FetchDescriptor<Vocabulary>(sortBy: [SortDescriptor(\.frequencyLevel)])
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func fetchAllGrammar() -> [Grammar] {
        let descriptor = FetchDescriptor<Grammar>(sortBy: [SortDescriptor(\.difficultyLevel)])
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    // MARK: - Level Calculation

    private func calculateLevel() {
        estimatedLevel = PlacementTestService.calculateLevel(answers: placementAnswers)
    }

    // MARK: - Finish

    /// 결과 화면(또는 스킵)에서 닉네임 설정 단계로 이동하기 전에 레벨을 저장합니다.
    private func saveResultAndGoToNickname(completedPlacementTest: Bool) {
        guard let userID = authManager.userID else { return }

        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        let profile: UserProfile
        if let existing = try? modelContext.fetch(descriptor).first {
            profile = existing
        } else {
            profile = UserProfile(userID: userID)
            modelContext.insert(profile)
        }

        profile.targetScore = selectedTarget
        profile.estimatedLevel = estimatedLevel
        profile.estimatedScore = GamificationService.defaultScore(forLevel: estimatedLevel)
        profile.hasCompletedPlacementTest = completedPlacementTest
        if completedPlacementTest {
            profile.lastPlacementTestAt = Date()
        }

        let gap = max(0, selectedTarget - estimatedLevel * 100 - 400)
        profile.dailyVocabGoal = min(40, max(10, 15 + gap / 50))
        profile.dailyGrammarGoal = min(20, max(5, 8 + gap / 80))

        try? modelContext.save()
        step = .nickname
    }

    /// 닉네임 단계 완료 후 호출. UserProfile을 저장하고 환영 화면으로 이동합니다.
    private func finishOnboardingStep(level: Int, savedNickname name: String?) {
        guard let userID = authManager.userID else { return }

        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        let profile: UserProfile
        if let existing = try? modelContext.fetch(descriptor).first {
            profile = existing
        } else {
            profile = UserProfile(userID: userID)
            modelContext.insert(profile)
        }

        profile.targetScore = selectedTarget
        profile.estimatedLevel = level
        profile.estimatedScore = GamificationService.defaultScore(forLevel: level)
        profile.hasCompletedOnboarding = true

        let gap = max(0, selectedTarget - level * 100 - 400)
        profile.dailyVocabGoal = min(40, max(10, 15 + gap / 50))
        profile.dailyGrammarGoal = min(20, max(5, 8 + gap / 80))

        try? modelContext.save()
        HapticManager.shared.playOnboardingComplete()

        savedNickname = name ?? profile.nickname
        withAnimation { step = .welcome }
    }

    private func finishOnboarding(level: Int) {
        guard let userID = authManager.userID else { return }

        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        let profile: UserProfile
        if let existing = try? modelContext.fetch(descriptor).first {
            profile = existing
        } else {
            profile = UserProfile(userID: userID)
            modelContext.insert(profile)
        }

        profile.targetScore = selectedTarget
        profile.estimatedLevel = level
        profile.estimatedScore = GamificationService.defaultScore(forLevel: level)
        profile.hasCompletedOnboarding = true
        profile.hasCompletedPlacementTest = (step == .result || step == .nickname || step == .welcome)

        let gap = max(0, selectedTarget - level * 100 - 400)
        profile.dailyVocabGoal = min(40, max(10, 15 + gap / 50))
        profile.dailyGrammarGoal = min(20, max(5, 8 + gap / 80))

        // pending name 적용 (기존 닉네임 없을 때만)
        try? modelContext.save()
        HapticManager.shared.playOnboardingComplete()

        savedNickname = profile.nickname
        withAnimation { step = .welcome }
    }
}

// MARK: - Placement Question

struct PlacementQuestion: Identifiable {
    let id = UUID()
    let type: QuestionType
    let question: String
    let options: [String]
    let correctAnswer: String
    let difficulty: Int  // 1=600, 2=700, 3=800, 4=900

    enum QuestionType {
        case vocabulary, grammar
    }
}
