//
//  NicknameSetupView.swift
//  Naelm
//
//  공통 닉네임 설정 컴포넌트.
//  온보딩 및 마이페이지에서 재사용됩니다.
//

import SwiftUI
import SwiftData

// MARK: - NicknameSetupView

/// 닉네임 설정 UI 컴포넌트.
/// 온보딩 마지막 단계 및 마이페이지 친구 탭 진입 시 사용됩니다.
struct NicknameSetupView: View {
    @Environment(AuthenticationManager.self) var authManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme

    /// 닉네임 저장 완료 콜백 (nil이면 나중에 설정 선택)
    var onComplete: (String?) -> Void
    /// false이면 "나중에 설정" 버튼 숨김 (온보딩에서 사용)
    var showSkip: Bool = true

    @State private var nickname: String = ""
    @State private var isSaving: Bool = false
    @State private var errorMessage: String? = nil

    /// 유효성 검사: 2~10자, 공백 불포함
    private var isValid: Bool {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 2 && trimmed.count <= 10 && !trimmed.contains(where: \.isWhitespace)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 32)

                // 아이콘
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 64))
                    .foregroundStyle(AppColor.primary)

                // 타이틀
                VStack(spacing: 8) {
                    Text("닉네임을 설정해주세요")
                        .font(.pretendardBold(22))
                        .multilineTextAlignment(.center)

                    Text("친구들에게 보여질 이름이에요\n실명과 다르게 설정할 수 있어요")
                        .font(.pretendardMedium(15))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                // 입력 필드
                VStack(alignment: .leading, spacing: 8) {
                    TextField("2~10자 한글/영문/숫자", text: $nickname)
                        .font(.pretendardMedium(17))
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color(.secondarySystemBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(isValid ? AppColor.primary : Color.clear, lineWidth: 2)
                        )
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: nickname) { _, newValue in
                            let filtered = newValue.filter { !$0.isWhitespace }
                            let capped = String(filtered.prefix(10))
                            if capped != newValue {
                                nickname = capped
                            }
                            errorMessage = nil
                        }

                    // 글자 수 표시
                    HStack {
                        if let error = errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(AppPalette.error)
                        }
                        Spacer()
                        Text("\(nickname.count)/10")
                            .font(.caption)
                            .foregroundStyle(nickname.count > 10 ? AppPalette.error : .secondary)
                    }
                }
                .padding(.horizontal, 16)

                Spacer(minLength: 24)

                // 버튼 영역
                VStack(spacing: 12) {
                    Button {
                        saveNickname()
                    } label: {
                        ZStack {
                            if isSaving {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Text("완료")
                                    .font(.pretendardSemiBold(17))
                            }
                        }
                        .frame(maxWidth: 280)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppPalette.forest)
                    .disabled(!isValid || isSaving)

                    if showSkip {
                        Button {
                            onComplete(nil)
                        } label: {
                            Text("나중에 설정")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer().frame(height: 32)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            // 게스트 입력 이름 또는 Apple 이름을 제안값으로 미리 채움 (공백 제거 후 10자 제한)
            let suggestion = authManager.pendingGuestName ?? authManager.pendingAppleName
            if nickname.isEmpty, let suggestion, !suggestion.isEmpty {
                let cleaned = suggestion.filter { !$0.isWhitespace }
                nickname = String(cleaned.prefix(10))
            }
        }
    }

    // MARK: - 닉네임 저장

    @MainActor
    private func saveNickname() {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            errorMessage = "2자 이상 입력해주세요"
            return
        }

        isSaving = true
        errorMessage = nil

        guard let userID = authManager.userID else {
            isSaving = false
            return
        }

        let predicate = #Predicate<UserProfile> { $0.userID == userID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        let existingProfile = try? modelContext.fetch(descriptor).first
        let profile: UserProfile
        if let existingProfile {
            profile = existingProfile
        } else {
            let newProfile = UserProfile(userID: userID)
            modelContext.insert(newProfile)
            profile = newProfile
        }
        profile.nickname = trimmed
        profile.hasExplicitlySetNickname = true
        try? modelContext.save()
        authManager.pendingGuestName = nil

        // 저장 완료 UI는 즉시 닫고, CloudKit 동기화는 실제 XP/스트릭으로 백그라운드 처리
        isSaving = false
        onComplete(trimmed)

        guard !userID.hasPrefix("guest_"), !userID.hasPrefix("dev_user_") else { return }
        FriendSyncService.shared.syncPublicProfileIfNeeded(userID: userID, context: modelContext)
    }
}

// MARK: - Preview

#Preview {
    @Previewable @State var auth = AuthenticationManager()
    NicknameSetupView { _ in }
        .environment(auth)
        .preferredColorScheme(.light)
}
