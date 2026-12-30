//
//  FriendSearchView.swift
//  Naelm
//
//  고유코드로 친구를 추가하고, 연락처에서 코드가 저장된 회원을 추천받는 Sheet.
//

import SwiftUI
import SwiftData
import UIKit

// MARK: - FriendSearchView

struct FriendSearchView: View {
    @Environment(AuthenticationManager.self) var authManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var friendCodeInput: String = ""
    @State private var lookupResult: PublicUserInfo?
    @State private var isSearching: Bool = false
    @State private var codeSearchError: String?
    @State private var actionAlertError: String?
    @State private var pendingRequestIDs: Set<String> = []
    @State private var addingFriendIDs: Set<String> = []
    @State private var existingFriendIDs: Set<String> = []
    @State private var showError: Bool = false
    @State private var didCopyCode: Bool = false

    private var myFriendCode: String {
        guard let myID = authManager.userID else { return "" }
        return FriendService.friendCode(from: myID)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppGradient.background(scheme: colorScheme).ignoresSafeArea()

                VStack(spacing: 12) {
                    myCodeCard
                        .padding(.horizontal, 16)
                        .padding(.top, 8)

                    codeLookupContent
                }
            }
            .navigationTitle("친구 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                        .foregroundStyle(AppColor.primary)
                }
            }
            .onAppear {
                loadExistingFriends()
            }
            .alert("오류", isPresented: $showError) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(actionAlertError ?? "알 수 없는 오류가 발생했어요")
            }
        }
    }

    private var myCodeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("내 친구 코드")
                .font(.pretendardSemiBold(14))
                .foregroundStyle(.secondary)

            HStack {
                Text(myFriendCode)
                    .font(.pretendardBold(18))
                    .foregroundStyle(AppColor.primary)
                Spacer()
                Button {
                    UIPasteboard.general.string = myFriendCode
                    HapticManager.shared.playTap()
                    withAnimation { didCopyCode = true }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        withAnimation { didCopyCode = false }
                    }
                } label: {
                    Label(didCopyCode ? "복사됨" : "복사", systemImage: didCopyCode ? "checkmark" : "doc.on.doc")
                        .font(.pretendardSemiBold(13))
                }
                .buttonStyle(.bordered)
                .tint(AppColor.primary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 16, scheme: colorScheme)
    }

    private var codeLookupContent: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "number")
                    .foregroundStyle(.secondary)

                TextField("예: NAELM-12AB34CD", text: $friendCodeInput)
                    .font(.pretendardMedium(16))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .onSubmit {
                        lookupByCode()
                    }

                Button("조회") {
                    lookupByCode()
                }
                .font(.pretendardSemiBold(13))
                .buttonStyle(.borderedProminent)
                .tint(AppPalette.forest)
                .disabled(friendCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.secondarySystemBackground))
            )
            .padding(.horizontal, 16)

            if isSearching {
                Spacer()
                ProgressView().tint(AppColor.primary)
                Spacer()
            } else if let error = codeSearchError {
                Spacer()
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Spacer()
            } else if let result = lookupResult {
                ScrollView {
                    SearchResultRowView(
                        isAlreadyFriend: existingFriendIDs.contains(result.publicID),
                        isPending: pendingRequestIDs.contains(result.publicID),
                        isAdding: addingFriendIDs.contains(result.publicID),
                        info: result,
                        onAddFriend: { addFriend(result) }
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
            } else {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("친구 코드를 입력해서 정확히 찾을 수 있어요")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private func lookupByCode() {
        let code = FriendService.normalizedFriendCode(friendCodeInput)
        guard code.count == 14 else {
            lookupResult = nil
            codeSearchError = "친구 코드 형식이 올바르지 않아요 (예: NAELM-12AB34CD)"
            return
        }
        friendCodeInput = code

        isSearching = true
        codeSearchError = nil
        lookupResult = nil
        Task {
            do {
                let user = try await FriendService.shared.lookupUser(friendCode: code)
                await MainActor.run {
                    guard let user else {
                        codeSearchError = "해당 코드의 사용자를 찾지 못했어요"
                        isSearching = false
                        return
                    }

                    let myPublicID = authManager.userID.map { FriendService.publicID(from: $0) }
                    if user.publicID == myPublicID {
                        codeSearchError = "내 코드는 친구 추가 대상이 아니에요"
                        lookupResult = nil
                    } else {
                        lookupResult = user
                    }
                    isSearching = false
                }
            } catch {
                await MainActor.run {
                    codeSearchError = "조회에 실패했어요. 잠시 후 다시 시도해주세요."
                    isSearching = false
                }
            }
        }
    }

    private func loadExistingFriends() {
        guard let myID = authManager.userID else { return }
        let predicate = #Predicate<Friendship> { $0.userID == myID }
        let descriptor = FetchDescriptor<Friendship>(predicate: predicate)
        let friendships = (try? modelContext.fetch(descriptor)) ?? []

        existingFriendIDs = Set(friendships.filter { $0.isFriend }.map { FriendService.publicID(from: $0.friendID) })
        pendingRequestIDs = Set(friendships.filter { $0.isPending }.map { FriendService.publicID(from: $0.friendID) })
    }

    private func addFriend(_ info: PublicUserInfo) {
        guard let myID = authManager.userID,
              !addingFriendIDs.contains(info.publicID) else { return }
        let myNickname = fetchMyNickname()
        addingFriendIDs.insert(info.publicID)

        Task {
            defer { addingFriendIDs.remove(info.publicID) }
            do {
                let alreadySent = try await FriendService.shared.hasPendingRequest(
                    fromUserID: myID,
                    toUserID: info.publicID
                )
                guard !alreadySent else {
                    pendingRequestIDs.insert(info.publicID)
                    return
                }

                let recordName = try await FriendService.shared.sendFriendRequest(
                    fromUserID: myID,
                    fromNickname: myNickname,
                    toPublicID: info.publicID
                )

                let friendship = Friendship(
                    userID: myID,
                    friendID: info.publicID,
                    isPending: true,
                    requestedByMe: true,
                    friendNickname: info.nickname,
                    cloudRequestRecordID: recordName
                )
                modelContext.insert(friendship)
                try? modelContext.save()

                pendingRequestIDs.insert(info.publicID)
            } catch {
                actionAlertError = "친구 요청에 실패했어요. 다시 시도해주세요."
                showError = true
            }
        }
    }

    private func fetchMyNickname() -> String {
        guard let myID = authManager.userID else { return "" }
        let predicate = #Predicate<UserProfile> { $0.userID == myID }
        let descriptor = FetchDescriptor<UserProfile>(predicate: predicate)
        return (try? modelContext.fetch(descriptor).first?.nickname) ?? ""
    }
}

// MARK: - SearchResultRowView

private struct SearchResultRowView: View {
    let isAlreadyFriend: Bool
    let isPending: Bool
    var isAdding: Bool = false
    let info: PublicUserInfo
    let onAddFriend: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var avatarInitial: String {
        String(info.nickname.prefix(1))
    }

    private var level: Int {
        GamificationService.level(fromTotalXP: info.totalXP)
    }

    private var currentLevelLabel: String {
        TOEICScoreRange.fromEstimatedLevel(info.estimatedLevel).label
    }

    var body: some View {
        HStack(spacing: 12) {
            // 아바타
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [AppPalette.forest, AppPalette.leaf],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 44)
                Text(avatarInitial)
                    .font(.pretendardBold(18))
                    .foregroundStyle(.white)
            }

            // 닉네임 + 레벨/코드
            VStack(alignment: .leading, spacing: 3) {
                Text(info.nickname)
                    .font(.pretendardSemiBold(15))
                Text("\(info.friendCode) · Lv.\(level)")
                    .font(.pretendard(13))
                    .foregroundStyle(.secondary)
                Text("현재 \(currentLevelLabel) / 목표 \(info.targetScore)점")
                    .font(.pretendard(12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // 관계 상태 버튼
            if isAlreadyFriend {
                Label("친구", systemImage: "checkmark")
                    .font(.pretendardMedium(13))
                    .foregroundStyle(.secondary)
            } else if isPending {
                Text("요청됨")
                    .font(.pretendardMedium(13))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(Color(.tertiarySystemFill))
                    )
            } else {
                Button {
                    onAddFriend()
                } label: {
                    Group {
                        if isAdding {
                            ProgressView().tint(.white)
                        } else {
                            Text("친구 추가")
                                .font(.pretendardSemiBold(13))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(AppPalette.forest)
                    )
                }
                .disabled(isAdding)
            }
        }
        .padding(14)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 18)
                    .fill(
                        LinearGradient(
                            colors: [AppPalette.forest.opacity(0.06), AppPalette.leaf.opacity(0.03), Color.clear],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                RoundedRectangle(cornerRadius: 18)
                    .stroke(
                        LinearGradient(
                            colors: [AppPalette.leaf.opacity(0.4), AppPalette.forest.opacity(0.15), AppPalette.leaf.opacity(0.2)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
        )
    }
}

// MARK: - Preview

#Preview {
    @Previewable @State var auth = AuthenticationManager()
    FriendSearchView()
        .environment(auth)
}
