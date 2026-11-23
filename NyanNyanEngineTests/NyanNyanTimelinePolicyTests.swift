//
//  NyanNyanTimelinePolicyTests.swift
//  NyanNyanEngineTests
//
//  Created by Tetsuya Nishikawa on 2026/09/22.
//  Copyright © 2026 Tetsuya Nishikawa. All rights reserved.
//

import XCTest
@testable import NyanNyanEngine

class NyanNyanTimelinePolicyTests: XCTestCase {

    //Firestoreにドキュメントを置く前から動くことを固定しておく。
    //遠隔の設定が読めないことを「取りに行かない」と扱うと、置き忘れた日に
    //全利用者のタイムラインが黙って止まる
    func testFetchesWithoutAnyRemoteRecord() {
        let policy = NyanNyanTimelinePolicy()

        XCTAssertTrue(policy.allowsFetch(requestedBy: .app,
                                         lastFetchedAt: nil,
                                         asOf: Date(),
                                         hasFetchedSinceLaunch: true))
        XCTAssertEqual(policy.tweetCount, 10)
    }

    //取りに行ったことが無いうちから間隔を当てると、入れ直した直後の
    //利用者がにゃんにゃ先生しか見られない
    func testFetchesWhenItHasNeverFetched() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 1800])

        XCTAssertTrue(policy.allowsFetch(requestedBy: .app,
                                         lastFetchedAt: nil,
                                         asOf: Date(),
                                         hasFetchedSinceLaunch: true))
    }

    //境界の両側を見るのは、片側だけだと不等号の向きが逆でも通るため
    func testWaitsTheGivenTimeBeforeFetchingOnItsOwn() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 1800])
        let now = Date()

        XCTAssertFalse(policy.allowsFetch(requestedBy: .app,
                                          lastFetchedAt: now.addingTimeInterval(-1799),
                                          asOf: now,
                                          hasFetchedSinceLaunch: true))
        XCTAssertTrue(policy.allowsFetch(requestedBy: .app,
                                         lastFetchedAt: now.addingTimeInterval(-1800),
                                         asOf: now,
                                         hasFetchedSinceLaunch: true))
    }

    //求めた側で間隔が変わらないと、引っ張って更新したのに何も起きない時間が
    //30分続き、壊れているように見える
    func testWaitsLessForWhatTheUserAsked() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 1800,
                                                                   "user_cooldown_seconds": 60])
        let now = Date()
        let twoMinutesAgo = now.addingTimeInterval(-120)

        XCTAssertFalse(policy.allowsFetch(requestedBy: .app,
                                          lastFetchedAt: twoMinutesAgo,
                                          asOf: now,
                                          hasFetchedSinceLaunch: true))
        XCTAssertTrue(policy.allowsFetch(requestedBy: .user,
                                         lastFetchedAt: twoMinutesAgo,
                                         asOf: now,
                                         hasFetchedSinceLaunch: true))
    }

    //ログインした直後に並んでいるのはログインする前の一覧で、間隔を当てると
    //本人ではない一覧を見せたまま待たせることになる
    func testDoesNotWaitAfterTheAccountChanged() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 1800])
        let now = Date()

        XCTAssertFalse(policy.allowsFetch(requestedBy: .app,
                                          lastFetchedAt: now,
                                          asOf: now,
                                          hasFetchedSinceLaunch: true))
        XCTAssertTrue(policy.allowsFetch(requestedBy: .accountChange,
                                         lastFetchedAt: now,
                                         asOf: now,
                                         hasFetchedSinceLaunch: true))
    }

    //投稿してくれた人には、そのにゃんごをすぐ見せたい
    func testDoesNotWaitAfterTheUserPosted() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 1800])
        let now = Date()

        XCTAssertFalse(policy.allowsFetch(requestedBy: .app,
                                          lastFetchedAt: now,
                                          asOf: now,
                                          hasFetchedSinceLaunch: true))
        XCTAssertTrue(policy.allowsFetch(requestedBy: .ownPost,
                                        lastFetchedAt: now,
                                        asOf: now,
                                        hasFetchedSinceLaunch: true))
    }

    //一覧を端末へ保存していないため、起動し直した直後は手元に何も無い。
    //そこへ間隔を当てると、開き直すたびに空の画面が出る。
    //2回目からは当てることも同じテストで見ているのは、素通りが起動後
    //ずっと続くと、間隔そのものが無いのと変わらなくなるため
    func testFetchesOnTheFirstTryAfterLaunchAndWaitsAfterThat() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 1800])
        let now = Date()

        XCTAssertTrue(policy.allowsFetch(requestedBy: .app,
                                         lastFetchedAt: now,
                                         asOf: now,
                                         hasFetchedSinceLaunch: false))
        XCTAssertFalse(policy.allowsFetch(requestedBy: .app,
                                          lastFetchedAt: now,
                                          asOf: now,
                                          hasFetchedSinceLaunch: true))
    }

    //遠隔で止められることが、支払いに対する最後の手当てになる。
    //取りに行った実績が無くても止まることを見ている
    func testStopsFetchingWhenTurnedOffRemotely() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["enabled": false])

        XCTAssertFalse(policy.allowsFetch(requestedBy: .user,
                                          lastFetchedAt: nil,
                                          asOf: Date(),
                                          hasFetchedSinceLaunch: true))
    }

    //起動後の1回目は間隔を当てない扱いにしたため、止める仕組みが
    //その抜け道を通って無効にならないことを見ておく
    func testStopsFetchingWhenTurnedOffEvenOnTheFirstTry() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["enabled": false])

        XCTAssertFalse(policy.allowsFetch(requestedBy: .accountChange,
                                          lastFetchedAt: nil,
                                          asOf: Date(),
                                          hasFetchedSinceLaunch: false))
    }

    func testAsksForTheNumberOfPostsGivenRemotely() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["count": 5])

        XCTAssertEqual(policy.tweetCount, 5)
    }

    //上限を超えた値をそのまま渡さないのは、遠隔で配る値が支払い額を直接決めるため
    func testHoldsTheNumberOfPostsDownToTheCeiling() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["count": 1000])

        XCTAssertEqual(policy.tweetCount, 20)
    }

    //0以下をそのまま渡すとXが400を返し、全利用者のタイムラインが黙って出なくなる
    func testAsksForAtLeastOnePost() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["count": 0])

        XCTAssertEqual(policy.tweetCount, 1)
    }

    //遠隔から配られる値は、想定した型で届くとは限らない。読めない値を0や空と
    //して扱うと、それが「取りに行かない」や「際限なく取りに行く」へ化ける
    func testFallsBackToItsOwnValuesWhenTheRecordIsUnreadable() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["enabled": "true",
                                                                   "count": "5",
                                                                   "app_cooldown_seconds": "30分"])
        let now = Date()

        XCTAssertEqual(policy.tweetCount, 10)
        XCTAssertTrue(policy.allowsFetch(requestedBy: .app,
                                         lastFetchedAt: nil,
                                         asOf: now,
                                         hasFetchedSinceLaunch: true))
        XCTAssertFalse(policy.allowsFetch(requestedBy: .app,
                                          lastFetchedAt: now.addingTimeInterval(-1799),
                                          asOf: now,
                                          hasFetchedSinceLaunch: true))
    }

    //間隔を0にすると止めないことを固定しておく。公開後に絞るための仕組みだが、
    //絞りすぎたときに戻す手段が無いと、アプリの更新を待つことになる
    func testFetchesEveryTimeWhenTheGivenIntervalIsZero() {
        let policy = NyanNyanTimelinePolicy(firestoreConfigRecord: ["app_cooldown_seconds": 0])
        let now = Date()

        XCTAssertTrue(policy.allowsFetch(requestedBy: .app,
                                         lastFetchedAt: now,
                                         asOf: now,
                                         hasFetchedSinceLaunch: true))
    }
}
