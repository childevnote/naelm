//
//  MyPageViewModel.swift
//  Naelm
//
//  마이페이지 비즈니스 로직 ViewModel.
//  ──────────────────────────────────────────────
//  역할:
//    1. 프로필/스트릭/XP/문제유형 통계 데이터 로드
//    2. 목표 점수 업데이트
//    3. 전체 초기화 (온보딩 재진입)
//    4. 계정 삭제 (Apple 토큰 취소 포함)
//  ──────────────────────────────────────────────

import SwiftUI
import SwiftData
import AuthenticationServices
import os

@MainActor
@Observable
final class MyPageViewModel {

    // MARK: - Published State

    var profile: UserProfile?
    var streak: Int = 0
    var totalXP: Int = 0
    var categoryCorrect: [String: Int] = [:]
    var categoryIncorrect: [String: Int] = [:]
    var isLoading: Bool = false

    // MARK: - Dependencies (주입)

    private let modelContext: ModelContext
    private let authManager: AuthenticationManager

    // MARK: - Init

    init(modelContext: ModelContext, authManager: AuthenticationManager) {
        self.modelContext = modelContext
        self.authManager = authManager
    }

    // MARK: - Load Data

    /// 마이페이지에 필요한 모든 데이터를 로드합니다.
    func loadData() {
        guard let userID = authManager.userID else { return }

        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        profile = try? modelContext.fetch(FetchDescriptor<UserProfile>(predicate: predicate)).first

        // 타이머는 15초로 고정 (설정 기능 없음)
        if let p = profile {
            p.timerEnabled = true
            p.vocabTimerSeconds = 15
            p.grammarTimerSeconds = 15
            
            // 기존 사용자의 estimatedScore가 0인 경우 (estimatedLevel > 0일 때만) 기본 점수로 보정
            if p.estimatedScore == 0 && p.estimatedLevel > 0 {
                p.estimatedScore = GamificationService.defaultScore(forLevel: p.estimatedLevel)
                try? modelContext.save()
            }
        }

        streak = GamificationService.currentStreak(userID: userID, context: modelContext)
        totalXP  = GamificationService.totalXP(userID: userID, context: modelContext)

        let grammarPred = #Predicate<LearningProgress> {
            $0.userID == userID && $0.itemType == "grammar"
        }
        let progresses = (try? modelContext.fetch(FetchDescriptor<LearningProgress>(predicate: grammarPred))) ?? []
        var correctMap: [String: Int] = [:]
        var incorrectMap: [String: Int] = [:]
        for p in progresses {
            let cat = p.grammar?.category ?? "Other"
            correctMap[cat, default: 0] += p.correctCount
            incorrectMap[cat, default: 0] += p.incorrectCount
        }
        categoryCorrect = correctMap
        categoryIncorrect = incorrectMap
    }

    // MARK: - Update Target Score

    /// 목표 점수를 변경하고 일일 목표량을 자동 조정합니다.
    func updateTargetScore(_ newScore: Int) {
        guard let p = profile else { return }
        p.targetScore = newScore
        let gap = max(0, newScore - p.estimatedLevel * 100 - 400)
        p.dailyVocabGoal    = min(40, max(10, 15 + gap / 50))
        p.dailyGrammarGoal  = min(20, max(5,  8  + gap / 80))
        try? modelContext.save()
        profile = p
        FriendSyncService.shared.syncPublicProfileIfNeeded(userID: p.userID, context: modelContext)
    }

    // MARK: - Reset Onboarding

    /// 모든 학습 데이터를 삭제하고 온보딩을 재진입합니다.
    func resetOnboarding() {
        guard let userID = authManager.userID else { return }
        deleteUserData(userID: userID, includeFriendships: false)
        try? modelContext.save()
        authManager.needsOnboarding = true
    }

    // MARK: - Delete Account

    /// 계정을 삭제합니다. (async — 호출 측에서 Task로 감쌀 것)
    /// 반환값: Apple 토큰 철회 성공 여부 (게스트/개발 계정은 true)
    @discardableResult
    func deleteAccount(
        identityToken: String? = nil,
        authorizationCode: String? = nil,
        signOutImmediately: Bool = true
    ) async -> Bool {
        guard let userID = authManager.userID else { return true }
        var revokeSucceeded = true

        // Apple Sign In 토큰 취소 (App Store Guideline 5.1.1 v 필수)
        if !userID.hasPrefix("guest_") && !userID.hasPrefix("dev_user_") {
            if let identityToken, !identityToken.isEmpty {
                revokeSucceeded = await AppleTokenServerClient.revoke(
                    userID: userID,
                    identityToken: identityToken,
                    authorizationCode: authorizationCode
                )
            } else {
                AppLogger.auth.warning("No identityToken provided for Apple token revocation")
                revokeSucceeded = false
            }
            await FriendService.shared.deletePublicData(for: userID)
            try? await ICloudProgressBackupService.shared.deleteBackup(userID: userID)
        }

        NotificationService.shared.cancelDailyReminder()
        WidgetDataProvider.shared.clear()
        UserDefaults.standard.removeObject(forKey: "naelm.guest_id")
        performLocalDeletion(userID: userID, shouldSignOut: signOutImmediately || revokeSucceeded)
        return revokeSucceeded
    }

    // MARK: - Private Helpers

    private func performLocalDeletion(userID: String, shouldSignOut: Bool) {
        deleteUserData(userID: userID, includeFriendships: true)
        try? modelContext.save()
        KeychainHelper.delete(key: KeychainHelper.userIDKey)
        KeychainHelper.delete(key: KeychainHelper.authCodeKey)
        if shouldSignOut {
            authManager.signOut()
        }
    }

    /// userID에 해당하는 모든 사용자 데이터를 삭제합니다 (DRY 원칙).
    private func deleteUserData(userID: String, includeFriendships: Bool) {
        let profilePred = #Predicate<UserProfile> { $0.userID == userID }
        deleteItems(UserProfile.self, predicate: profilePred)

        let progressPred = #Predicate<LearningProgress> { $0.userID == userID }
        deleteItems(LearningProgress.self, predicate: progressPred)

        let activityPred = #Predicate<UserActivity> { $0.userID == userID }
        deleteItems(UserActivity.self, predicate: activityPred)

        let scorePred = #Predicate<MonthlyScore> { $0.userID == userID }
        deleteItems(MonthlyScore.self, predicate: scorePred)

        let bookmarkPred = #Predicate<BookmarkedWord> { $0.userID == userID }
        deleteItems(BookmarkedWord.self, predicate: bookmarkPred)

        if includeFriendships {
            let publicID = FriendService.publicID(from: userID)
            let friendPred = #Predicate<Friendship> {
                $0.userID == userID || $0.friendID == userID || $0.friendID == publicID
            }
            deleteItems(Friendship.self, predicate: friendPred)
        }
    }

    private func deleteItems<T: PersistentModel>(
        _ type: T.Type,
        predicate: Predicate<T>
    ) {
        if let items = try? modelContext.fetch(FetchDescriptor<T>(predicate: predicate)) {
            items.forEach { modelContext.delete($0) }
        }
    }
}
