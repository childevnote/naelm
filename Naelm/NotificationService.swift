//
//  NotificationService.swift
//  Naelm
//
//  일일 학습 알림 서비스.
//  ──────────────────────────────────────────────
//  역할:
//    1. 알림 권한 요청 (최초 1회)
//    2. 오늘 단어/문법 학습이 미완료 시 당일 저녁 알림 예약
//    3. 학습 완료 시 당일 예약 알림 취소
//  ──────────────────────────────────────────────

import Foundation
import UserNotifications
import os

@MainActor
final class NotificationService {

    static let shared = NotificationService()

    private let center = UNUserNotificationCenter.current()

    /// 사용자 알림 설정 키 (SettingsView 토글과 공유)
    static let dailyReminderEnabledKey = "dailyReminderEnabled"

    /// 일일 알림 식별자 (취소 시 사용)
    private let morningReminderIdentifier = "naelm.daily.reminder.morning"
    private let eveningReminderIdentifier = "naelm.daily.reminder.evening"
    private let recurringMorningIdentifier = "naelm.daily.reminder.recurring.morning"
    private let recurringEveningIdentifier = "naelm.daily.reminder.recurring.evening"
    private let lookaheadDays = 14

    /// 하위 호환용 — 기존 단일 식별자 (제거 대상)
    private let dailyReminderIdentifier = "naelm.daily.reminder"

    private init() {}

    // MARK: - 권한 요청

    /// 알림 권한을 요청합니다. 이미 허용/거부된 경우 OS가 다시 묻지 않습니다.
    func requestPermissionIfNeeded() async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }

        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            AppLogger.session.info("알림 권한 요청 결과: \(granted)")
        } catch {
            AppLogger.session.error("알림 권한 요청 실패: \(error)")
        }
    }

    // MARK: - 일일 학습 알림 예약

    /// 사용자가 알림을 켠 경우:
    /// - 오늘 남은 미래 시간대(08시/20시)에는 현재 완료 상태에 맞춘 단발 알림 예약
    /// - 내일 이후에는 일반 반복 안내 알림 대신 오늘 미완료 상태가 다음 날로 넘어가지 않도록 날짜를 명시하여 예약
    func scheduleDailyReminderIfNeeded(
        vocabCompleted: Bool,
        grammarCompleted: Bool,
        reminderHour: Int = 20
    ) async {
        let isEnabled = UserDefaults.standard.object(forKey: Self.dailyReminderEnabledKey) as? Bool ?? true
        guard isEnabled else {
            cancelDailyReminder()
            return
        }

        // 권한 상태 확인
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional else {
            AppLogger.session.info("알림 권한 없음 — 알림 예약 건너뜀")
            return
        }

        cancelDailyReminder()

        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let todayHours: [(id: String, hour: Int)] = [
            (morningReminderIdentifier, 8),
            (eveningReminderIdentifier, reminderHour)
        ]

        // 1) 오늘 미완료 시, 아직 지나지 않은 오늘 시간대에만 상태 맞춤 알림 예약
        if !(vocabCompleted && grammarCompleted) {
            let body: String
            switch (vocabCompleted, grammarCompleted) {
            case (false, false):
                body = "오늘 단어와 문법 학습이 아직 남아 있어요! 지금 시작해볼까요? 📚"
            case (true, false):
                body = "단어 학습은 완료했네요! 문법 퀴즈도 도전해보세요 ✏️"
            case (false, true):
                body = "문법 퀴즈는 완료했네요! 오늘의 단어 학습도 해볼까요? 📖"
            default:
                body = "오늘의 토익 학습을 시작해볼까요? 📚"
            }

            for item in todayHours {
                var components = calendar.dateComponents([.year, .month, .day], from: today)
                components.hour = item.hour
                components.minute = 0
                guard let fireDate = calendar.date(from: components), fireDate > now else {
                    continue
                }

                let content = UNMutableNotificationContent()
                content.title = "Naelm — 오늘의 학습"
                content.body = body
                content.sound = .default
                content.badge = 1

                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let request = UNNotificationRequest(identifier: item.id, content: content, trigger: trigger)
                try? await center.add(request)
            }
        }

        // 2) 내일부터 14일간 아침/저녁 일반 학습 리마인더 예약 (앱을 며칠 열지 않아도 알림 유지)
        for dayOffset in 1...lookaheadDays {
            guard let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            let dayHours: [(id: String, hour: Int)] = [
                ("naelm.daily.day.\(dayOffset).morning", 8),
                ("naelm.daily.day.\(dayOffset).evening", reminderHour)
            ]
            for item in dayHours {
                var components = calendar.dateComponents([.year, .month, .day], from: targetDay)
                components.hour = item.hour
                components.minute = 0

                let content = UNMutableNotificationContent()
                content.title = "Naelm — 오늘의 학습"
                content.body = "오늘의 단어와 문법 학습을 시작해볼까요? 📚"
                content.sound = .default
                content.badge = 1

                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let request = UNNotificationRequest(identifier: item.id, content: content, trigger: trigger)
                try? await center.add(request)
            }
        }
    }

    // MARK: - 알림 취소

    /// 예약된 모든 일일 학습 알림을 취소합니다.
    func cancelDailyReminder() {
        var ids = [
            morningReminderIdentifier,
            eveningReminderIdentifier,
            recurringMorningIdentifier,
            recurringEveningIdentifier,
            dailyReminderIdentifier
        ]
        for dayOffset in 1...lookaheadDays {
            ids.append("naelm.daily.day.\(dayOffset).morning")
            ids.append("naelm.daily.day.\(dayOffset).evening")
        }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        AppLogger.session.info("일일 학습 알림 취소됨")
    }
}
