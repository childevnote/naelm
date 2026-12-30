//
//  CardViewModel.swift
//  Naelm
//
//  단어 카드 학습 화면의 ViewModel.
//  ──────────────────────────────────────────────
//  역할:
//    1. 사용자 목표 점수에 맞는 단어로 카드 덱 구성
//    2. 스와이프 이벤트를 LearningSessionManager에 전달
//    3. 15초 타이머 관리 (시간 초과 → 자동 "학습할게요")
//    4. 오늘 학습한 단어 수 추적
//  ──────────────────────────────────────────────

import Foundation
import SwiftData

@MainActor
@Observable
final class CardViewModel {

// MARK: - State

var cardDeck: [Vocabulary] = []
var sessionStats: SessionStats = SessionStats()
var isSessionComplete: Bool = false
/// 마지막 endSession 후 변동된 추정 점수 (5의 배수, View → LessonResult 전달용)
var lastScoreDelta: Int = 0
var isLoading: Bool = false

/// 오늘 학습한 단어 수 (전체 세션 합산)
var todayWordCount: Int = 0
/// 오늘 목표 단어 수
var dailyGoal: Int = 20
/// 사용자 목표 점수
var targetScore: Int = 700
/// 사용자 추정 수준 (frequencyLevel 1~5)
var estimatedLevel: Int = 2

    /// 15초 카드 타이머
    var timerRemaining: Double = 15.0
    var isTimerRunning: Bool = false

    /// 타이머 기능 활성화 여부 (프로필에서 로드)
    var timerEnabled: Bool = true
    /// 프로필에서 설정한 커스텀 타이머 시간 (초)
    var customTimerSeconds: Int = 15

    /// 제한 시간 — 프로필 커스텀 설정 우선, 없으면 목표 점수 기반
    var timerDuration: Double { Double(customTimerSeconds) }

// MARK: - Dependencies

private let sessionManager: LearningSessionManager
private var timer: Timer?

init(sessionManager: LearningSessionManager) {
    self.sessionManager = sessionManager
}

// MARK: - Load Deck

func loadDeck(userID: String, context: ModelContext) {
    isLoading = true
    isSessionComplete = false

    // 1) 사용자 프로필에서 목표 점수 & 일일 목표 & 수준 로드
    loadUserProfile(userID: userID, context: context)
    loadTodayCount(userID: userID, context: context)
    let remainingGoal = max(1, dailyGoal - todayWordCount)

    // 2) 모든 단어 진행 기록 조회 (숙달 vs 미래 복습 대기 분리)
    let now = Date()
    let progressPred = #Predicate<LearningProgress> {
        $0.userID == userID && $0.itemType == "vocabulary"
    }
    let allProgresses = (try? context.fetch(FetchDescriptor<LearningProgress>(predicate: progressPred))) ?? []
    let masteredIDs = Set(allProgresses.filter(\.isMastered).compactMap { $0.vocabulary?.wordID })
    let scheduledFutureProgresses = allProgresses
        .filter { !$0.isMastered && $0.nextReviewDate > now }
        .sorted { $0.nextReviewDate < $1.nextReviewDate }
    let scheduledFutureIDs = Set(scheduledFutureProgresses.compactMap { $0.vocabulary?.wordID })
    let scheduledFutureOrder = scheduledFutureProgresses.compactMap(\.vocabulary)

    // 3) 전체 단어 로드
    let allDescriptor = FetchDescriptor<Vocabulary>(sortBy: [SortDescriptor(\.frequencyLevel)])
    let allVocab = (try? context.fetch(allDescriptor)) ?? []

    // 4) SRS 복습 대상 조회
    let srsReview = SpacedRepetitionService.fetchDueVocabulary(userID: userID, context: context)

    // 5) 공용 순수 셀렉터로 중복/난이도 버그 없이 덱 조립
    cardDeck = StudyDeckSelector.selectDeck(
        allItems: allVocab,
        dueItems: srsReview,
        masteredIDs: masteredIDs,
        scheduledFutureIDs: scheduledFutureIDs,
        scheduledFutureOrder: scheduledFutureOrder,
        estimatedLevel: estimatedLevel,
        targetScore: targetScore,
        sessionCount: remainingGoal,
        srsRatio: 0.5,
        maxWarmup: 2,
        shuffleMain: false,
        idOf: \.wordID,
        levelOf: \.frequencyLevel
    )

    sessionManager.startSession(userID: userID)
    sessionStats = sessionManager.stats
    isLoading = false
    if !cardDeck.isEmpty {
        startTimer()
    }
}

/// estimatedLevel(0~5)을 Vocabulary/Grammar 레벨(1~4)로 안전하게 변환합니다.
static func frequencyLevel(fromEstimatedLevel level: Int) -> Int {
    StudyDeckSelector.frequencyLevel(fromEstimatedLevel: level)
}

// MARK: - Handle Swipe

func handleSwipe(vocabulary: Vocabulary, direction: SwipeDirection, context: ModelContext) {
    let knewIt = direction == .left  // 왼쪽 = "알고있어요"
    // 타이머에서 경과 시간 계산 (응답시간 = 전체 타이머 - 남은 시간)
    let elapsed = timerEnabled ? (timerDuration - max(0, timerRemaining)) : nil
    sessionManager.recordVocabularySwipe(
        vocabulary: vocabulary,
        knewIt: knewIt,
        responseTime: elapsed,
        context: context
    )

    todayWordCount += 1

    // sessionManager 통계를 동기화
    sessionStats = sessionManager.stats

    // 마지막 카드가 아닐 때: 타이머를 새로 시작 (pauseTimer 상태에서 스와이프한 경우도 포함)
    let swipedCount = sessionStats.wordsStudied
    if swipedCount < cardDeck.count {
        startTimer()
    }
}

func handleAllCardsSwiped(context: ModelContext) {
    lastScoreDelta = sessionManager.endSession(context: context, isVocabularyOnly: false)
    sessionStats = sessionManager.stats
    isSessionComplete = true
    stopTimer()
    timerRemaining = 0
    HapticManager.shared.playCelebration()
}

/// 복습 대기 단어가 있는지 체크
func hasReviewWords(context: ModelContext) -> Bool {
    let userID = sessionManager.userID
    let predicate = #Predicate<LearningProgress> {
        $0.userID == userID && $0.markedForReview == true && $0.isMastered == false && $0.itemType == "vocabulary"
    }
    return ((try? context.fetchCount(FetchDescriptor<LearningProgress>(predicate: predicate))) ?? 0) > 0
}

/// 복습 대기 단어로 덱 구성
func loadReviewDeck(context: ModelContext) {
    isSessionComplete = false
    let userID = sessionManager.userID
    let predicate = #Predicate<LearningProgress> {
        $0.userID == userID && $0.markedForReview == true && $0.isMastered == false && $0.itemType == "vocabulary"
    }
    let progresses = (try? context.fetch(FetchDescriptor<LearningProgress>(predicate: predicate))) ?? []
    var deck = progresses.compactMap(\.vocabulary).shuffled()
    deck = Array(deck.prefix(dailyGoal))
    cardDeck = deck
    sessionManager.startSession(userID: userID)
    sessionStats = sessionManager.stats
    startTimer()
}

// MARK: - Timer
    // ARCH FIX: Timer closure now uses Task @MainActor to avoid retain cycle and thread-safety issues
    func startTimer() {
        guard timerEnabled else { return }
        timerRemaining = timerDuration
        isTimerRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isTimerRunning else { return }
                self.timerRemaining -= 0.1
                if self.timerRemaining <= 0 {
                    self.timerExpired()
                }
            }
        }
    }

    /// 타이머 일시정지 (카드 뒤집기 중)
    func pauseTimer() {
        isTimerRunning = false
    }

    /// 타이머 재개 (카드 앞면 복귀)
    func resumeTimer() {
        guard timerEnabled else { return }
        isTimerRunning = true
    }

    func resetTimer() {
        timerRemaining = timerDuration
    }

    func stopTimer() {
        isTimerRunning = false
        timer?.invalidate()
        timer = nil
    }

/// 타이머 만료 콜백
var onTimerExpired: (() -> Void)?

private func timerExpired() {
    isTimerRunning = false
    timerRemaining = 0
    HapticManager.shared.playIncorrect()
    onTimerExpired?()
}

// MARK: - Private

    private func loadUserProfile(userID: String, context: ModelContext) {
        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        if let profile = try? context.fetch(descriptor).first {
            targetScore = profile.targetScore
            dailyGoal = profile.dailyVocabGoal
            estimatedLevel = profile.estimatedLevel
            timerEnabled = profile.timerEnabled
            customTimerSeconds = profile.vocabTimerSeconds
        }
    }

    private func loadTodayCount(userID: String, context: ModelContext) {
        if let activity = GamificationService.todayActivity(userID: userID, context: context) {
            todayWordCount = activity.wordsStudied
        } else {
            todayWordCount = 0
        }
    }
}
