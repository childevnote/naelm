//
//  NaelmTests.swift
//  NaelmTests
//
//  핵심 로직 유닛 테스트

import Testing
import Foundation
import SwiftData
import CloudKit
@testable import Naelm

// MARK: - SM-2 Algorithm Tests

@MainActor
struct SM2AlgorithmTests {

    @Test func correctAnswerIncreasesInterval() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let result = SpacedRepetitionService.calculate(
            quality: 4,
            currentInterval: 1,
            currentRepetitions: 1,
            currentEaseFactor: 2.5,
            now: fixedNow
        )
        #expect(result.repetitions == 2)
        #expect(result.interval == 6)
        #expect(result.easeFactor >= 2.3)
        let expectedDate = Calendar.current.date(byAdding: .day, value: 6, to: fixedNow)!
        #expect(result.nextReviewDate == expectedDate)
    }

    @Test func incorrectAnswerResetsInterval() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let result = SpacedRepetitionService.calculate(
            quality: 1,
            currentInterval: 6,
            currentRepetitions: 3,
            currentEaseFactor: 2.5,
            now: fixedNow
        )
        #expect(result.repetitions == 0)
        #expect(result.interval == 0)
        #expect(result.nextReviewDate == fixedNow.addingTimeInterval(600))
    }

    @Test func perfectAnswerGivesHighEaseFactor() async throws {
        let result = SpacedRepetitionService.calculate(
            quality: 5,
            currentInterval: 1,
            currentRepetitions: 0,
            currentEaseFactor: 2.5
        )
        #expect(result.easeFactor >= 2.5)
        #expect(result.repetitions == 1)
    }

    @Test func easeFactorNeverBelowMinimum() async throws {
        let result = SpacedRepetitionService.calculate(
            quality: 3,
            currentInterval: 1,
            currentRepetitions: 0,
            currentEaseFactor: 1.3)
        #expect(result.easeFactor >= 1.3)
    }

    @Test func qualityIsClampedTo0And5() async throws {
        let low = SpacedRepetitionService.calculate(quality: -5, currentInterval: 1, currentRepetitions: 0, currentEaseFactor: 2.5)
        #expect(low.repetitions == 0)

        let high = SpacedRepetitionService.calculate(quality: 10, currentInterval: 1, currentRepetitions: 0, currentEaseFactor: 2.5)
        #expect(high.repetitions == 1)
    }

    @Test func fetchNewVocabularyWorksBeyond100StudiedWords() throws {
        let schema = Schema([
            Vocabulary.self,
            VocabularyMeaning.self,
            Grammar.self,
            LearningProgress.self,
            UserActivity.self,
            UserProfile.self,
            MonthlyScore.self,
            Friendship.self,
            BookmarkedWord.self,
        ])
        let config = ModelConfiguration(
            "test_vocab_beyond_100_\(UUID().uuidString)",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        var vocabs: [Vocabulary] = []
        for i in 1...130 {
            let v = Vocabulary(wordID: "w_\(i)", english: "word\(i)", korean: "뜻\(i)", frequencyLevel: (i <= 100 ? 1 : 2))
            context.insert(v)
            vocabs.append(v)
        }
        // 첫 100개 학습 완료 처리
        for i in 0..<100 {
            let p = LearningProgress(userID: "u1", itemType: "vocabulary", vocabulary: vocabs[i])
            p.isMastered = true
            context.insert(p)
        }
        try context.save()

        let nextWords = SpacedRepetitionService.fetchNewVocabulary(userID: "u1", limit: 10, context: context)
        #expect(nextWords.count == 10)
        #expect(nextWords.allSatisfy { $0.frequencyLevel == 2 })
    }
}

// MARK: - DashboardLaunchAction URL Tests

@MainActor
struct DashboardLaunchActionTests {

    @Test func vocabularyURL() {
        let url = URL(string: "naelm://study/vocabulary")!
        #expect(DashboardLaunchAction(url: url) == .startVocabulary)
    }

    @Test func grammarURL() {
        let url = URL(string: "naelm://study/grammar")!
        #expect(DashboardLaunchAction(url: url) == .startGrammar)
    }

    @Test func reviewURL() {
        let url = URL(string: "naelm://study/review")!
        #expect(DashboardLaunchAction(url: url) == .startReview)
    }

    @Test func unknownPathReturnsNil() {
        let url = URL(string: "naelm://study/unknown")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }

    @Test func wrongSchemeReturnsNil() {
        let url = URL(string: "https://study/vocabulary")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }

    @Test func schemeCaseInsensitive() {
        let url = URL(string: "NAELM://study/vocabulary")!
        #expect(DashboardLaunchAction(url: url) == .startVocabulary)
    }

    @Test func pathCaseInsensitive() {
        let url = URL(string: "naelm://study/VOCABULARY")!
        #expect(DashboardLaunchAction(url: url) == .startVocabulary)
    }

    @Test func hostCaseInsensitive() {
        let url = URL(string: "naelm://STUDY/grammar")!
        #expect(DashboardLaunchAction(url: url) == .startGrammar)
    }

    @Test func missingHostReturnsNil() {
        let url = URL(string: "naelm:///vocabulary")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }

    @Test func extraTrailingSlashReturnsNil() {
        let url = URL(string: "naelm://study/vocabulary/")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }
}

// MARK: - TOEIC Score Range & Level Mapping Tests

@MainActor
struct TOEICScoreRangeTests {

    @Test func frequencyLevelsForTarget600() {
        let levels = TOEICScoreRange.frequencyLevels(forTarget: 600)
        #expect(levels == [1])
    }

    @Test func frequencyLevelsBelow600FallsBackToRange600() {
        #expect(TOEICScoreRange.rangesUpTo(target: 500) == [.range600])
    }

    @Test func frequencyLevelsForTarget900() {
        let levels = TOEICScoreRange.frequencyLevels(forTarget: 900)
        #expect(levels == [1, 2, 3, 4])
    }

    @Test func estimatedLevelMapsToValidFrequencyRange() {
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 0) == 1)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 1) == 1)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 2) == 1)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 3) == 2)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 4) == 3)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 5) == 4)
    }
}

// MARK: - GamificationService Tests

@MainActor
struct GamificationServiceTests {

    @Test func level1WhenXPIsZero() {
        #expect(GamificationService.level(fromTotalXP: 0) == 1)
    }

    @Test func level1BeforeFirstThreshold() {
        #expect(GamificationService.level(fromTotalXP: 99) == 1)
    }

    @Test func level2AtExactThreshold() {
        #expect(GamificationService.level(fromTotalXP: 100) == 2)
    }

    @Test func level3AtCorrectCumulativeXP() {
        #expect(GamificationService.level(fromTotalXP: 300) == 3)
    }

    @Test func level4AtCorrectCumulativeXP() {
        #expect(GamificationService.level(fromTotalXP: 600) == 4)
    }

    @Test func levelNeverBelowOne() {
        #expect(GamificationService.level(fromTotalXP: -100) >= 1)
    }

    @Test func progressZeroAtLevelStart() {
        #expect(GamificationService.levelProgress(fromTotalXP: 0) == 0.0)
    }

    @Test func progressNeverNegativeForNegativeXP() {
        #expect(GamificationService.levelProgress(fromTotalXP: -50) == 0.0)
    }

    @Test func progressHalfwayThroughLevel() {
        let p = GamificationService.levelProgress(fromTotalXP: 50)
        #expect(abs(p - 0.5) < 0.01)
    }

    @Test func progressDoesNotExceedOne() {
        #expect(GamificationService.levelProgress(fromTotalXP: 100_000) <= 1.0)
    }

    @Test func xpToNextLevelFromZero() {
        #expect(GamificationService.xpToNextLevel(fromTotalXP: 0) == 100)
    }

    @Test func xpToNextLevelAtLevel2Start() {
        #expect(GamificationService.xpToNextLevel(fromTotalXP: 100) == 200)
    }

    @Test func xpToNextLevelNeverNegative() {
        #expect(GamificationService.xpToNextLevel(fromTotalXP: 999_999) >= 0)
    }

    @Test func levelAndProgressConsistent() {
        for xp in stride(from: 0, to: 10_000, by: 50) {
            let p = GamificationService.levelProgress(fromTotalXP: xp)
            #expect(p >= 0.0 && p <= 1.0, "xp=\(xp): progress \(p) out of range")
        }
    }

    @Test func streakPersistsNextMorningBeforeTodayStudy() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!

        let map: [Date: Bool] = [
            yesterday: true,
            twoDaysAgo: true
        ]
        #expect(GamificationService.calculateStreak(goalMetByDay: map, now: today, calendar: calendar) == 2)
    }

    @Test func streakBreaksAfterMissedFullDay() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!
        let map: [Date: Bool] = [twoDaysAgo: true]
        #expect(GamificationService.calculateStreak(goalMetByDay: map, now: today, calendar: calendar) == 0)
    }

    @Test func applyScoreDeltaClampsToTargetScore() {
        let result = GamificationService.applyScoreDelta(currentScore: 695, delta: 15, targetScore: 700)
        #expect(result == 700)
        let floored = GamificationService.applyScoreDelta(currentScore: 5, delta: -10, targetScore: 700)
        #expect(floored == 0)
    }
}

// MARK: - Grammar Data & Blank Substitution Tests

@MainActor
struct GrammarQualityTests {

    @Test func blankSentenceUsesWordBoundaries() {
        let result = QuizViewModel.blankSentence("The meeting will be held in Seoul.", target: "in")
        #expect(result == "The meeting will be held ___ Seoul.")

        let meeting = QuizViewModel.blankSentence("The meeting ends in five minutes.", target: "in")
        #expect(!meeting.contains("meet___g"))
        #expect(meeting.contains("ends ___ five"))
    }

    @Test func allBundledGrammarEntriesBlankCleanlyAndHaveKoreanCategory() throws {
        let url = try #require(Bundle.main.url(forResource: "Grammar", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        #expect(items.count == 860)

        var unmappedCategories = Set<String>()
        var brokenBlanks: [String] = []
        for item in items {
            let gid = item["grammarID"] as? String ?? "?"
            let example = item["correctExample"] as? String ?? ""
            let target = item["blankTarget"] as? String ?? ""
            let category = item["category"] as? String ?? ""
            if QuizCategoryChartView.categoryKoreanNames[category] == nil {
                unmappedCategories.insert(category)
            }
            let blanked = QuizViewModel.blankSentence(example, target: target)
            if !blanked.contains("___") {
                brokenBlanks.append(gid)
            }
        }
        #expect(unmappedCategories.isEmpty, "Unmapped categories: \(unmappedCategories)")
        #expect(brokenBlanks.isEmpty, "Broken blanks: \(brokenBlanks)")
    }
}

// MARK: - FriendService & Backup Payload Tests

struct FriendAndBackupHelperTests {

    @Test func friendCodeNormalization() {
        #expect(FriendService.normalizedFriendCode("naelm-ab12cd34") == "NAELM-AB12CD34")
        #expect(FriendService.normalizedFriendCode("ab12-cd34") == "NAELM-AB12CD34")
        let generated = FriendService.friendCode(from: "user_12345")
        #expect(generated.hasPrefix("NAELM-"))
        #expect(generated.count == 14)
    }

    @Test func hashedPublicIDIsDeterministicAndHex64() {
        let a = FriendService.publicID(from: "apple_user_abc")
        let b = FriendService.publicID(from: "apple_user_abc")
        #expect(a == b)
        #expect(a.count == 64)
        // Idempotent when already hashed
        #expect(FriendService.publicID(from: a) == a)
    }

    @Test func profilePayloadBackwardCompatibilityAndNewFields() throws {
        // 구버전 JSON (estimatedScore, hasExplicitlySetNickname 없음)
        let legacyJSON = """
        {
          "targetScore": 800,
          "estimatedLevel": 3,
          "hasCompletedOnboarding": true,
          "hasCompletedPlacementTest": true,
          "dailyVocabGoal": 20,
          "dailyGrammarGoal": 10,
          "timerEnabled": true,
          "vocabTimerSeconds": 15,
          "grammarTimerSeconds": 15,
          "nickname": "테스터",
          "nicknameChangedAt": null,
          "isPublicProfileRegistered": true
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ProfilePayload.self, from: legacyJSON)
        #expect(decoded.targetScore == 800)
        #expect(decoded.estimatedScore == nil)
        #expect(decoded.hasExplicitlySetNickname == nil)
    }
}

// MARK: - FriendService Schema Fallback Tests

struct FriendServiceSchemaFallbackTests {

    private func makeSampleRecord() -> CKRecord {
        let recordID = CKRecord.ID(recordName: "profile_test")
        let record = CKRecord(recordType: "UserPublicProfile", recordID: recordID)
        record["publicID"] = "abc123" as CKRecordValue
        record["nickname"] = "테스터" as CKRecordValue
        record["friendCode"] = "NAELM-AB12CD34" as CKRecordValue
        record["estimatedLevel"] = Int64(3) as CKRecordValue
        record["targetScore"] = Int64(850) as CKRecordValue
        record["monthlyXP"] = Int64(120) as CKRecordValue
        record["monthlyXPMonth"] = "2026-12" as CKRecordValue
        record["totalXP"] = Int64(500) as CKRecordValue
        record["streak"] = Int64(5) as CKRecordValue
        record["weeklyXP"] = Int64(40) as CKRecordValue
        return record
    }

    @Test func stage1FallbackPreservesFriendCodeAndCoreFields() {
        let record = makeSampleRecord()
        FriendService.stripOptionalFieldsForSchemaFallback(record, includeFriendCode: false)

        #expect(record["estimatedLevel"] == nil)
        #expect(record["targetScore"] == nil)
        #expect(record["monthlyXPMonth"] == nil)

        #expect(record["friendCode"] as? String == "NAELM-AB12CD34")
        #expect(record["publicID"] as? String == "abc123")
        #expect(record["nickname"] as? String == "테스터")
        #expect(record["monthlyXP"] as? Int64 == 120)
        #expect(record["totalXP"] as? Int64 == 500)
        #expect(record["streak"] as? Int64 == 5)
        #expect(record["weeklyXP"] as? Int64 == 40)
    }

    @Test func stage2FallbackClearsFriendCodeAndKeepsCoreFields() {
        let record = makeSampleRecord()
        FriendService.stripOptionalFieldsForSchemaFallback(record, includeFriendCode: true)

        #expect(record["estimatedLevel"] == nil)
        #expect(record["targetScore"] == nil)
        #expect(record["monthlyXPMonth"] == nil)
        #expect(record["friendCode"] == nil)

        #expect(record["publicID"] as? String == "abc123")
        #expect(record["nickname"] as? String == "테스터")
        #expect(record["monthlyXP"] as? Int64 == 120)
        #expect(record["totalXP"] as? Int64 == 500)
    }
}

// MARK: - Placement Test & Weekly Retest Tests

struct PlacementTestServiceTests {

    @Test func weeklyCooldownBoundaries() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(PlacementTestService.canTakeRetest(lastTestAt: nil, now: base) == true)
        #expect(PlacementTestService.daysUntilNextRetest(lastTestAt: nil, now: base) == 0)

        #expect(PlacementTestService.canTakeRetest(lastTestAt: base, now: base) == false)
        #expect(PlacementTestService.daysUntilNextRetest(lastTestAt: base, now: base) == 7)

        let sixDaysLater = Calendar.current.date(byAdding: .day, value: 6, to: base)!
        #expect(PlacementTestService.canTakeRetest(lastTestAt: base, now: sixDaysLater) == false)
        #expect(PlacementTestService.daysUntilNextRetest(lastTestAt: base, now: sixDaysLater) == 1)

        let sevenDaysLater = Calendar.current.date(byAdding: .day, value: 7, to: base)!
        #expect(PlacementTestService.canTakeRetest(lastTestAt: base, now: sevenDaysLater) == true)
        #expect(PlacementTestService.daysUntilNextRetest(lastTestAt: base, now: sevenDaysLater) == 0)

        let eightDaysLater = Calendar.current.date(byAdding: .day, value: 8, to: base)!
        #expect(PlacementTestService.canTakeRetest(lastTestAt: base, now: eightDaysLater) == true)
    }

    @Test func symmetricLevelCalculation() {
        var answers: [(level: Int, correct: Bool)] = []
        // s600 = 5, s700 = 2, s800 = 5, s900 = 5 → total 17 → Lv 5
        for _ in 0..<5 { answers.append((1, true)) }
        for i in 0..<5 { answers.append((2, i < 2)) }
        for _ in 0..<5 { answers.append((3, true)) }
        for _ in 0..<5 { answers.append((4, true)) }
        #expect(PlacementTestService.calculateLevel(answers: answers) == 5)

        // total < 4 → Lv 1
        let lowAnswers: [(level: Int, correct: Bool)] = [(1, true), (2, true), (3, true), (4, false)]
        #expect(PlacementTestService.calculateLevel(answers: lowAnswers) == 1)

        // s600 = 3, s700 = 0, s800 = 0, s900 = 0 → total 3 < 4 → Lv 1
        let threeOnly: [(level: Int, correct: Bool)] = [(1, true), (1, true), (1, true), (2, false)]
        #expect(PlacementTestService.calculateLevel(answers: threeOnly) == 1)

        // s600 = 3, s700 = 1 → total 4 → Lv 2
        let lv2: [(level: Int, correct: Bool)] = [(1, true), (1, true), (1, true), (2, true)]
        #expect(PlacementTestService.calculateLevel(answers: lv2) == 2)
    }

    @MainActor
    @Test func generateQuestionsProduces20UniqueItems() {
        var vocabs: [Vocabulary] = []
        var grammars: [Grammar] = []
        for level in 1...4 {
            for i in 0..<10 {
                vocabs.append(Vocabulary(
                    wordID: "v_\(level)_\(i)",
                    english: "word\(level)_\(i)",
                    korean: "뜻\(level)_\(i)",
                    partOfSpeech: "명사",
                    frequencyLevel: level
                ))
                grammars.append(Grammar(
                    grammarID: "g_\(level)_\(i)",
                    title: "title\(level)_\(i)",
                    explanation: "exp",
                    toeicPart: "Part 5",
                    difficultyLevel: level,
                    correctExample: "Team \(level)-\(i) completed project\(level)\(i) ahead of schedule.",
                    blankTarget: "project\(level)\(i)",
                    distractors: "alpha, beta, gamma"
                ))
            }
        }
        let questions = PlacementTestService.generateQuestions(vocabList: vocabs, grammarList: grammars)
        #expect(questions.count == 20)
        #expect(Set(questions.map(\.question)).count == 20)
        for level in 1...4 {
            #expect(questions.filter { $0.difficulty == level }.count == 5)
        }
    }
}

// MARK: - StudyDeckSelector Tests

struct StudyDeckSelectorTests {

    private struct Item: Equatable {
        let id: String
        let level: Int
    }

    private func makeCatalog(perLevel: Int = 20) -> [Item] {
        (1...4).flatMap { level in
            (0..<perLevel).map { Item(id: "L\(level)_\($0)", level: level) }
        }
    }

    @Test func target600DoesNotLeakHigherLevels() {
        let all = makeCatalog(perLevel: 20)
        let deck = StudyDeckSelector.selectDeck(
            allItems: all,
            dueItems: [],
            masteredIDs: [],
            scheduledFutureIDs: [],
            estimatedLevel: 2,
            targetScore: 600,
            sessionCount: 15,
            srsRatio: 0.5,
            maxWarmup: 2,
            idOf: \.id,
            levelOf: \.level
        )
        #expect(deck.count == 15)
        #expect(deck.allSatisfy { $0.level == 1 })
    }

    @Test func target900Level800DrawsHigherBucketFromLevel4Only() {
        let all = makeCatalog(perLevel: 30)
        let deck = StudyDeckSelector.selectDeck(
            allItems: all,
            dueItems: [],
            masteredIDs: [],
            scheduledFutureIDs: [],
            estimatedLevel: 4, // freq 3 (800점대)
            targetScore: 900,  // targetLevels [1,2,3,4], higher [4]
            sessionCount: 20,
            srsRatio: 0.5,
            maxWarmup: 0,      // main deck only
            idOf: \.id,
            levelOf: \.level
        )
        #expect(deck.count == 20)
        #expect(deck.filter { $0.level == 3 }.count == 8) // 40%
        #expect(deck.filter { $0.level == 4 }.count == 12) // 60% strictly higher
        #expect(deck.filter { $0.level == 1 || $0.level == 2 }.isEmpty)
    }

    @Test func scheduledFutureItemsExcludedFromNewDeck() {
        let all = makeCatalog(perLevel: 20)
        let futureIDs = Set(all.filter { $0.level == 1 }.prefix(10).map(\.id))
        let deck = StudyDeckSelector.selectDeck(
            allItems: all,
            dueItems: [],
            masteredIDs: [],
            scheduledFutureIDs: futureIDs,
            estimatedLevel: 2,
            targetScore: 600,
            sessionCount: 10,
            srsRatio: 0.5,
            maxWarmup: 2,
            idOf: \.id,
            levelOf: \.level
        )
        #expect(deck.count == 10)
        #expect(deck.allSatisfy { !futureIDs.contains($0.id) })
    }

    @Test func fallsBackToScheduledFutureOnlyWhenAllUnseenExhausted() {
        let all = [Item(id: "a", level: 1), Item(id: "b", level: 1), Item(id: "c", level: 1)]
        let deck = StudyDeckSelector.selectDeck(
            allItems: all,
            dueItems: [],
            masteredIDs: [],
            scheduledFutureIDs: Set(["a", "b"]),
            scheduledFutureOrder: [Item(id: "a", level: 1), Item(id: "b", level: 1)],
            estimatedLevel: 2,
            targetScore: 600,
            sessionCount: 3,
            srsRatio: 0.5,
            maxWarmup: 0,
            idOf: \.id,
            levelOf: \.level
        )
        #expect(deck.count == 3)
        #expect(deck.first?.id == "c")
    }
}

// MARK: - Score, Review & Mastery Tests

@MainActor
struct ScoreAndMasteryTests {

    @Test func applyScoreDeltaDoesNotDropWhenCurrentExceedsTarget() {
        let updated = GamificationService.applyScoreDelta(currentScore: 800, delta: 10, targetScore: 700)
        #expect(updated == 800)

        let negative = GamificationService.applyScoreDelta(currentScore: 800, delta: -10, targetScore: 700)
        #expect(negative == 790)

        let normalCap = GamificationService.applyScoreDelta(currentScore: 695, delta: 10, targetScore: 700)
        #expect(normalCap == 700)
    }

    @Test func vocabSessionUpdatesScoreAndReviewDoesNotCountTowardsDailyGoal() throws {
        let schema = Schema([
            Vocabulary.self,
            VocabularyMeaning.self,
            Grammar.self,
            LearningProgress.self,
            UserActivity.self,
            UserProfile.self,
            MonthlyScore.self,
            Friendship.self,
            BookmarkedWord.self,
        ])
        let config = ModelConfiguration(
            "test_score_vocab_\(UUID().uuidString)",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let profile = UserProfile(userID: "u_score", targetScore: 900)
        profile.estimatedLevel = 2
        profile.estimatedScore = 600
        profile.dailyVocabGoal = 5
        context.insert(profile)

        let words = (0..<5).map { Vocabulary(wordID: "sw_\($0)", english: "w\($0)", korean: "t\($0)", frequencyLevel: 1) }
        words.forEach { context.insert($0) }
        try context.save()

        let sm = LearningSessionManager()
        sm.startSession(userID: "u_score")
        for w in words {
            sm.recordVocabularySwipe(vocabulary: w, knewIt: true, responseTime: 2.0, context: context)
        }
        let delta = sm.endSession(context: context, isVocabularyOnly: false, syncPublicProfile: false)
        #expect(delta == 10)
        #expect(profile.estimatedScore == 610)

        // 복습 세션은 wordsStudied를 증가시키지 않아야 함
        let beforeWords = GamificationService.todayActivity(userID: "u_score", context: context)?.wordsStudied ?? 0
        sm.startSession(userID: "u_score")
        sm.recordVocabularySwipe(vocabulary: words[0], knewIt: true, responseTime: 2.0, context: context)
        _ = sm.endSession(context: context, isVocabularyOnly: true, countTowardsDailyGoal: false, syncPublicProfile: false)
        let afterWords = GamificationService.todayActivity(userID: "u_score", context: context)?.wordsStudied ?? 0
        #expect(afterWords == beforeWords)
    }

    @Test func masteryAchievedAfterSlowCorrectAndSteadyAnswers() throws {
        let schema = Schema([
            Vocabulary.self,
            VocabularyMeaning.self,
            Grammar.self,
            LearningProgress.self,
            UserActivity.self,
            UserProfile.self,
            MonthlyScore.self,
            Friendship.self,
            BookmarkedWord.self,
        ])
        let config = ModelConfiguration(
            "test_mastery_\(UUID().uuidString)",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let vocab = Vocabulary(wordID: "m1", english: "resilient", korean: "탄력적인", frequencyLevel: 2)
        context.insert(vocab)
        try context.save()

        // 1회 느린 정답 (q=3 → EF 2.36) + 이후 보통 속도 정답 4회 (q=4 → EF 2.36 유지, streak=5)
        SpacedRepetitionService.recordVocabularyReview(vocabulary: vocab, quality: 3, userID: "u_m", context: context)
        for _ in 0..<4 {
            SpacedRepetitionService.recordVocabularyReview(vocabulary: vocab, quality: 4, userID: "u_m", context: context)
        }
        let progress = try context.fetch(FetchDescriptor<LearningProgress>()).first
        #expect(progress?.streak == 5)
        #expect((progress?.easeFactor ?? 0) >= 2.2)
        #expect(progress?.isMastered == true)
    }
}

// MARK: - Security Validation Tests

struct SecurityValidationTests {

    @Test func nicknameValidationAllowsOnlyKoreanAndASCIIAlphanumeric() {
        #expect(FriendService.isValidNickname("낼름러") == true)
        #expect(FriendService.isValidNickname("TOEIC900") == true)
        #expect(FriendService.isValidNickname("a1") == true)
        #expect(FriendService.isValidNickname("가나다라마바사아자차") == true)

        #expect(FriendService.isValidNickname("a") == false)
        #expect(FriendService.isValidNickname("가나다라마바사아자차카") == false)
        #expect(FriendService.isValidNickname("토익 왕") == false)
        #expect(FriendService.isValidNickname("토익\u{200B}왕") == false)
        #expect(FriendService.isValidNickname("\u{202E}abc") == false)
        #expect(FriendService.isValidNickname("user!") == false)
    }
}
