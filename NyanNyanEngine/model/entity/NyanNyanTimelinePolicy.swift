//
//  NyanNyanTimelinePolicy.swift
//  NyanNyanEngine
//
//  Created by Tetsuya Nishikawa on 2026/09/22.
//  Copyright © 2026 Tetsuya Nishikawa. All rights reserved.
//

import Foundation

struct NyanNyanTimelinePolicy {
    //きっかけを真偽値で渡さないのは、呼び出し側に「trueが自動」という対応表が
    //要り、取り違えがそのまま支払い額として出るため
    enum Requester {
        case app
        case user
        case accountChange
        case ownPost
    }

    private let isEnabled: Bool
    let tweetCount: Int
    private let appCooldown: TimeInterval
    private let userCooldown: TimeInterval

    init(firestoreConfigRecord: [String: Any]? = nil) {
        //Xが受け付ける100まで許さないのは、遠隔で配る値の役目が公開後に絞ることで
        //あり、増やす側の余地を残す理由が無いため
        let fewestTweets = 1
        let mostTweets = 20

        self.isEnabled = (firestoreConfigRecord?["enabled"] as? Bool) ?? true
        self.tweetCount = (firestoreConfigRecord?["count"] as? Int)
            .map { min(max($0, fewestTweets), mostTweets) }
            ?? 10
        self.appCooldown = (firestoreConfigRecord?["app_cooldown_seconds"] as? Int)
            .map(TimeInterval.init)
            ?? 30 * 60
        self.userCooldown = (firestoreConfigRecord?["user_cooldown_seconds"] as? Int)
            .map(TimeInterval.init)
            ?? 60
    }

    //取りに行ってよいかをここで答えているのは、判断に要る材料が揃っているのが
    //この型だけのため。呼び出し側へ配ると、件数と間隔の組み合わせごとに
    //同じ判断が写される
    func allowsFetch(requestedBy requester: Requester,
                     lastFetchedAt: Date?,
                     asOf now: Date,
                     hasFetchedSinceLaunch: Bool) -> Bool {
        guard self.isEnabled else { return false }
        //手元の一覧が空かどうかで見ないのは、誰もフォローしていない利用者や
        //応答を読めない利用者では一覧が空のままになり、何度でも間隔を
        //素通りできてしまうため。
        //止まっているかの判断より後に置いているのは、遠隔で止めたときは
        //一度も取っていなくても止まりきってほしいため
        guard hasFetchedSinceLaunch else { return true }
        guard let lastFetchedAt = lastFetchedAt else { return true }
        return now.timeIntervalSince(lastFetchedAt) >= self.cooldown(for: requester)
    }

    private func cooldown(for requester: Requester) -> TimeInterval {
        switch requester {
        case .app:
            return self.appCooldown
        case .user:
            return self.userCooldown
        case .accountChange, .ownPost:
            return 0
        }
    }
}
