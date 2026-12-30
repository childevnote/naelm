//
//  FriendSyncService.swift
//  Naelm
//
//  앱 실행 시 CloudKit Public DB에 최신 통계를 자동 동기화하는 서비스.
//  ──────────────────────────────────────────────
//  역할:
//    1. 인증된 유저의 XP/스트릭/주간XP를 계산
//    2. isPublicProfileRegistered == true이면 upsertPublicProfile 호출
//  ──────────────────────────────────────────────

import Foundation
import SwiftData
import os

// MARK: - FriendSyncService

@MainActor
final class FriendSyncService {

    static let shared = FriendSyncService()

    private init() {}

    /// 앱 실행 시 공개 프로필을 최신 통계로 업데이트합니다.
    /// 에러는 무시하며 백그라운드에서 조용히 처리됩니다.
    func syncPublicProfileIfNeeded(
        userID: String,
        context: ModelContext
    ) {
        guard !userID.hasPrefix("guest_"), !userID.hasPrefix("dev_user_") else { return }
        Task {
            await syncPublicProfile(userID: userID, context: context)
        }
        syncAcceptedOutgoingRequests(userID: userID, context: context)
    }

    /// 공개 프로필을 최신 통계로 CloudKit Public DB에 동기화하고, 성공 시에만 isPublicProfileRegistered = true 설정합니다.
    @discardableResult
    func syncPublicProfile(
        userID: String,
        context: ModelContext
    ) async -> Bool {
        guard !userID.hasPrefix("guest_"), !userID.hasPrefix("dev_user_") else { return false }

        do {
            let predicate = #Predicate<UserProfile> { $0.userID == userID }
            let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
            guard let profile = try? context.fetch(descriptor).first,
                  !profile.nickname.isEmpty else { return false }

            let totalXP = GamificationService.totalXP(userID: userID, context: context)
            let streak = GamificationService.currentStreak(userID: userID, context: context)

            RankingService.updateMonthlyScore(userID: userID, context: context)
            let monthlyXP = RankingService.fetchOrCreateMonthlyScore(userID: userID, context: context).score
            let weeklyXP = calculateWeeklyXP(userID: userID, context: context)

            try await FriendService.shared.upsertPublicProfile(
                userID: userID,
                nickname: profile.nickname,
                monthlyXP: monthlyXP,
                totalXP: totalXP,
                streak: streak,
                weeklyXP: weeklyXP,
                estimatedLevel: profile.estimatedLevel,
                targetScore: profile.targetScore
            )
            if !profile.isPublicProfileRegistered {
                profile.isPublicProfileRegistered = true
                try? context.save()
            }
            AppLogger.friend.info("Public profile synced")
            return true
        } catch {
            AppLogger.friend.warning("Failed to sync public profile: \(error.localizedDescription)")
            return false
        }
    }

    /// 내가 보낸 요청의 수락/거절 및 기존 친구의 양방향 삭제("removed") 상태를 동기화합니다.
    func syncAcceptedOutgoingRequests(userID: String, context: ModelContext) {
        guard !userID.hasPrefix("guest_"), !userID.hasPrefix("dev_user_") else { return }

        Task {
            await syncFriendRelationships(userID: userID, context: context)
        }
    }

    func syncFriendRelationships(userID: String, context: ModelContext) async {
        guard !userID.hasPrefix("guest_"), !userID.hasPrefix("dev_user_") else { return }

        let predicate = #Predicate<Friendship> {
            $0.userID == userID &&
            ($0.isPending == true || $0.isFriend == true) &&
            $0.cloudRequestRecordID != ""
        }
        let descriptor = FetchDescriptor<Friendship>(predicate: predicate)
        let friendships = (try? context.fetch(descriptor)) ?? []
        guard !friendships.isEmpty else { return }

        var didChange = false
        for friendship in friendships {
            guard let info = try? await FriendService.shared.fetchSentRequest(
                recordName: friendship.cloudRequestRecordID
            ) else { continue }

            if friendship.requestedByMe && friendship.isPending && info.status == "accepted" {
                friendship.isFriend = true
                friendship.isPending = false
                didChange = true
                AppLogger.friend.info("Outgoing friend request accepted, updated local Friendship")
            } else if info.status == "declined" {
                if friendship.isPending {
                    friendship.isPending = false
                    didChange = true
                }
            } else if info.status == "removed" {
                if friendship.isFriend || friendship.isPending {
                    friendship.isFriend = false
                    friendship.isPending = false
                    didChange = true
                    AppLogger.friend.info("Friend removed remotely, updated local Friendship")
                }
            }
        }
        if didChange {
            try? context.save()
        }
    }

    /// 최근 7일 XP 합산
    private func calculateWeeklyXP(userID: String, context: ModelContext) -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: today),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return 0 }

        let predicate = #Predicate<UserActivity> {
            $0.userID == userID &&
            $0.activityDate >= sevenDaysAgo &&
            $0.activityDate < tomorrow
        }
        var descriptor = FetchDescriptor<UserActivity>(predicate: predicate)
        descriptor.propertiesToFetch = [\UserActivity.xpEarned]

        let activities = (try? context.fetch(descriptor)) ?? []
        return activities.reduce(0) { $0 + $1.xpEarned }
    }
}
