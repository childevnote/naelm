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
        // 각 수준별 5문제씩 = 20문제
        // 기존 Vocabulary/Grammar 데이터에서 수준별 선정
        let vocabs = fetchAllVocab()
        let grammars = fetchAllGrammar()

        var qs: [PlacementQuestion] = []
        // 전역 중복 방지 집합 (모든 호출 간 공유)
        var usedEnglish = Set<String>()
        var usedGrammarIDs = Set<String>()

        // 600점대 5문제: vocab level 1 (3) + grammar level 1 (2)
        qs += makeVocabQuestions(from: vocabs, level: 1, count: 3, targetLevel: 1, allVocabs: vocabs, usedEnglish: &usedEnglish)
        qs += makeGrammarQuestions(from: grammars, level: 1, count: 2, targetLevel: 1, usedGrammarIDs: &usedGrammarIDs)

        // 700점대 5문제: vocab level 2 (3) + grammar level 2 (2)
        qs += makeVocabQuestions(from: vocabs, level: 2, count: 3, targetLevel: 2, allVocabs: vocabs, usedEnglish: &usedEnglish)
        qs += makeGrammarQuestions(from: grammars, level: 2, count: 2, targetLevel: 2, usedGrammarIDs: &usedGrammarIDs)

        // 800점대 5문제: vocab level 3 (3) + grammar level 3 (2)
        qs += makeVocabQuestions(from: vocabs, level: 3, count: 3, targetLevel: 3, allVocabs: vocabs, usedEnglish: &usedEnglish)
        qs += makeGrammarQuestions(from: grammars, level: 3, count: 2, targetLevel: 3, usedGrammarIDs: &usedGrammarIDs)

        // 900점대 5문제: vocab level 4 (3) + grammar level 4 (2)
        qs += makeVocabQuestions(from: vocabs, level: 4, count: 3, targetLevel: 4, allVocabs: vocabs, usedEnglish: &usedEnglish)
        qs += makeGrammarQuestions(from: grammars, level: 4, count: 2, targetLevel: 4, usedGrammarIDs: &usedGrammarIDs)

        // 600→700→800→900 순서대로 배치 (섞지 않고 점점 어려워지게)
        placementQuestions = qs
        currentQ = 0
        placementAnswers = []
    }

    private func makeVocabQuestions(from vocabs: [Vocabulary], level: Int, count: Int, targetLevel: Int, allVocabs: [Vocabulary], usedEnglish: inout Set<String>) -> [PlacementQuestion] {
        // 전역 usedEnglish 집합에 없는 항목만 후보로 사용
        let filtered = vocabs.filter {
            $0.frequencyLevel == level && !usedEnglish.contains($0.english.lowercased())
        }.shuffled()
        var result: [PlacementQuestion] = []
        for v in filtered {
            guard result.count < count else { break }

            // 같은 품사에서 오답을 뽑되, 정답과 동일 korean이 아닌 것만
            let samePOS = allVocabs.filter {
                $0.partOfSpeech == v.partOfSpeech &&
                $0.korean != v.korean &&
                $0.english.lowercased() != v.english.lowercased()
            }
            var distractors = Array(samePOS.map(\.korean).shuffled().prefix(3))
            // 빈 문자열 필터링 및 중복 제거
            distractors = distractors.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0 != v.korean }
            // 부족하면 다른 단어에서 채움
            if distractors.count < 3 {
                let others = allVocabs.filter {
                    $0.korean != v.korean &&
                    !distractors.contains($0.korean) &&
                    !$0.korean.trimmingCharacters(in: .whitespaces).isEmpty
                }
                distractors += Array(others.map(\.korean).shuffled().prefix(3 - distractors.count))
            }
            // 최종 빈칸/정답과 동일한 보기 제거
            distractors = Array(Set(distractors)).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0 != v.korean }
            var options = [v.korean] + Array(distractors.prefix(3))
            options.shuffle()
            // 옵션이 4개 미만이면 건너뜀 (4지선다 보장)
            guard options.count >= 4 else { continue }
            usedEnglish.insert(v.english.lowercased())
            result.append(PlacementQuestion(
                type: .vocabulary,
                question: "'\(v.english)'의 뜻은?",
                options: options,
                correctAnswer: v.korean,
                difficulty: targetLevel
            ))
        }
        return result
    }

    private func makeGrammarQuestions(from grammars: [Grammar], level: Int, count: Int, targetLevel: Int, usedGrammarIDs: inout Set<String>) -> [PlacementQuestion] {
        let filtered = grammars.filter {
            $0.difficultyLevel == level && !usedGrammarIDs.contains($0.grammarID)
        }.shuffled()
        // blankTarget이 있고 correctExample에 실제로 포함되는 문법만 선택
        let validGrammars = filtered.filter { g in
            !g.blankTarget.isEmpty &&
            !g.correctExample.isEmpty &&
            !g.distractors.trimmingCharacters(in: .whitespaces).isEmpty
        }
        var usedTargets = Set<String>()
        var result: [PlacementQuestion] = []
        for g in validGrammars {
            guard result.count < count else { break }
            guard !usedTargets.contains(g.blankTarget.lowercased()) else { continue }

            let sentenceWithBlank = QuizViewModel.blankSentence(g.correctExample, target: g.blankTarget)
            guard sentenceWithBlank != g.correctExample else { continue }
            usedTargets.insert(g.blankTarget.lowercased())
            usedGrammarIDs.insert(g.grammarID)

            var seen = Set<String>([g.blankTarget.lowercased()])
            var distractors: [String] = []
            for raw in g.distractors.components(separatedBy: ",") {
                let d = raw.trimmingCharacters(in: .whitespaces)
                if !d.isEmpty && seen.insert(d.lowercased()).inserted {
                    distractors.append(d)
                }
            }
            let fallbacks = ["however", "therefore", "although", "moreover", "consequently", "nevertheless"]
            for f in fallbacks.shuffled() {
                guard distractors.count < 3 else { break }
                if seen.insert(f.lowercased()).inserted {
                    distractors.append(f)
                }
            }
            var options = [g.blankTarget] + Array(distractors.prefix(3))
            options.shuffle()

            result.append(PlacementQuestion(
                type: .grammar,
                question: sentenceWithBlank,
                options: options,
                correctAnswer: g.blankTarget,
                difficulty: targetLevel
            ))
        }
        return result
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
        // 각 구간별 정답 수 계산
        var scoreByLevel: [Int: Int] = [1: 0, 2: 0, 3: 0, 4: 0]
        for a in placementAnswers {
            if a.correct { scoreByLevel[a.level, default: 0] += 1 }
        }

        let s600 = scoreByLevel[1] ?? 0  // /5
        let s700 = scoreByLevel[2] ?? 0  // /5
        let s800 = scoreByLevel[3] ?? 0  // /5
        let s900 = scoreByLevel[4] ?? 0  // /5
        let totalCorrect = s600 + s700 + s800 + s900

        // 수준 결정 알고리즘:
        // 1) 해당 구간 3개 이상 맞춰야 해당 구간 인정
        // 2) 하위 구간 기본 점수 조건: 해당 구간 인정하려면 바로 아래 구간도 2개 이상 맞춰야 함
        // 3) 가장 높은 인정 구간을 수준으로 결정
        // 4) 어디도 인정 안되면 600점 미만

        var level = 1  // 기본: 600점 미만 → estimatedLevel 1

        if s600 >= 3 {
            level = 2  // 600점대
            if s700 >= 3 {
                level = 3  // 700점대
                if s800 >= 3 {
                    level = 4  // 800점대
                    if s900 >= 3 {
                        level = 5  // 900점대
                    }
                }
            }
        } else if s600 >= 2 && s700 >= 3 {
            level = 3
            if s800 >= 3 {
                level = 4
                if s900 >= 3 {
                    level = 5
                }
            }
        }

        // 보정: 전체 정답이 매우 적으면 하향
        if totalCorrect < 4 { level = 1 }

        estimatedLevel = level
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
