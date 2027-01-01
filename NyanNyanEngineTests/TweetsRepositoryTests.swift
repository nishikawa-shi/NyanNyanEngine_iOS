//
//  TweetsRepositoryTests.swift
//  NyanNyanEngineTests
//
//  Created by Tetsuya Nishikawa on 2026/09/06.
//  Copyright © 2026 Tetsuya Nishikawa. All rights reserved.
//

import XCTest
import UIKit
import RxSwift
import FirebaseFirestore
@testable import NyanNyanEngine

class TweetsRepositoryTests: XCTestCase {

    private var xAuthClient: StubXAuthClient!
    private var authRepository: StubAuthRepository!
    private var userDefaultsConnector: StubUserDefaultsConnector!
    private var firebaseClient: StubFirebaseClient!
    private var repository: TweetsRepository!
    private var disposeBag = DisposeBag()

    //ランナーが混み合うとタイマーの発火が遅れ、短い締め切りでは
    //壊れていないのに落ちるため。届けばその時点で先へ進む
    private let responseWaitLimit: TimeInterval = 30

    //2026-08-30 に実際の POST /2/tweets から受け取った応答
    private let postedTweetJson = """
        {
            "data": {
                "edit_history_tweet_ids": [
                    ""
                ],
                "id": "2093888122887221687",
                "text": "にゃーん🐾"
            }
        }
        """

    //2026-09-21時点の公式スキーマから組み立てた応答。タイムライン取得は
    //1回叩くごとにXへの支払いが発生するため、形の確認のためだけには呼んでいない
    private let timelineJson = """
        {
            "data": [
                {
                    "created_at": "2019-12-15T12:00:00.000Z",
                    "id": "2093888122887221687",
                    "edit_history_tweet_ids": ["2093888122887221687"],
                    "text": "28日は、ちょーいい日で、めっちゃ笑って、水飲んで寝た",
                    "author_id": "1568466609035161600"
                }
            ],
            "includes": {
                "users": [
                    {
                        "id": "1568466609035161600",
                        "name": "nishik",
                        "username": "nishik75",
                        "profile_image_url": "https://pbs.twimg.com/profile_images/1568466676425039874/vCcKwevh_normal.png"
                    }
                ]
            }
        }
        """

    override func setUp() {
        super.setUp()
        xAuthClient = StubXAuthClient()
        authRepository = StubAuthRepository()
        //ログイン済みの状態から始めるのは、v2のホームタイムラインが
        //「誰の」タイムラインかをURLで名指しし、自分のIDが要るため
        userDefaultsConnector = StubUserDefaultsConnector(records: ["user_id": "1568466609035161600"])
        firebaseClient = StubFirebaseClient()
        disposeBag = DisposeBag()
        //テストケースのプロパティで持つのは、ARCが「最後の使用」より先に
        //解放しうるため。ローカル変数へ束ねても生存はスコープ末尾まで保証されず、
        //解放されるとリポジトリのDisposeBagごと購読が外れて要求がどこへも流れない
        //時間切れを短くしているのは、方針が返らない経路を実際に通しても
        //テストが待たされないようにするため
        repository = TweetsRepository(userDefaultsConnector: userDefaultsConnector,
                                      xAuthClient: xAuthClient,
                                      authRepository: authRepository,
                                      firebaseClient: firebaseClient,
                                      policyReadTimeout: .milliseconds(50))
    }

    func testPostsToV2TweetsEndpoint() {
        xAuthClient.requestResult = .success(Data(postedTweetJson.utf8))

        repository.post(nekogo: "にゃーん🐾")

        let request = xAuthClient.executedRequests.first
        XCTAssertEqual(request?.url?.absoluteString, "https://api.x.com/2/tweets")
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    //v1.1は本文をクエリへ載せていたため、JSON本体へ移ったことを固定しておく。
    //一致ではなく包含で見るのは、ハッシュタグ設定が本文の末尾へ足されるため
    func testCarriesNekogoInJsonBody() {
        xAuthClient.requestResult = .success(Data(postedTweetJson.utf8))

        repository.post(nekogo: "にゃーん🐾")

        guard let body = xAuthClient.executedRequests.first?.httpBody,
            let decoded = try? JSONDecoder().decode([String: String].self, from: body) else {
                return XCTFail("投稿本文がJSONとして読めなかった")
        }
        XCTAssertTrue(decoded["text"]?.contains("にゃーん🐾") ?? false)
    }

    //ポイントの根拠をXが返した本文に置くのは、送ろうとした猫語ではなく
    //Xに残った猫語で階級が決まるようにするため
    func testAwardsNekosanPointWithTextXKept() {
        xAuthClient.requestResult = .success(Data(postedTweetJson.utf8))

        repository.post(nekogo: "にゃーん🐾")

        XCTAssertEqual(authRepository.postedTexts, ["にゃーん🐾"])
    }

    //届かなかった猫語にポイントを払うと、投稿していない回数ぶん階級が上がり、
    //階級が投稿の記録として読めなくなる
    func testAwardsNoNekosanPointWhenPostFails() {
        xAuthClient.requestResult = .failure(.unauthorized)

        repository.post(nekogo: "にゃーん🐾")

        XCTAssertTrue(authRepository.postedTexts.isEmpty)
    }

    //2026-09-06 時点の公式スキーマでは text は必須だが、v2は値を持たない属性を
    //応答へ書かない規約のため、応答の形は将来も動きうる。1つ欠けただけで
    //デコードは丸ごと失敗するので、投稿が成立した事実まで巻き添えにすると、
    //Xには猫語が残ったのに階級だけ据え置かれる
    func testAwardsNekosanPointWhenResponseLacksText() {
        let textlessJson = """
            {
                "data": {
                    "id": "2093888122887221687"
                }
            }
            """
        xAuthClient.requestResult = .success(Data(textlessJson.utf8))

        repository.post(nekogo: "にゃーん🐾")

        XCTAssertTrue(authRepository.postedTexts.first?.contains("にゃーん🐾") ?? false)
    }

    //応答をまったく読めなかったときも、Xが受け取った事実はHTTPの成否が示している
    func testAwardsNekosanPointFromSentNekogoWhenResponseIsUnreadable() {
        xAuthClient.requestResult = .success(Data("{}".utf8))

        repository.post(nekogo: "にゃーん🐾")

        XCTAssertEqual(authRepository.postedTexts.count, 1)
        XCTAssertTrue(authRepository.postedTexts.first?.contains("にゃーん🐾") ?? false)
    }

    //2つの更新の違いは先頭へ戻すかどうかだけのため、両方向を固定しておく。
    //どちらかへ倒れていると、引っ張って更新のたびに見ていた位置を失う
    func testScrollsListToTopWhenAsked() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var scrolledToTop = false
        repository.listScrollUpExecuted
            .subscribe(onNext: { _ in scrolledToTop = true })
            .disposed(by: disposeBag)

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: true) { }

        XCTAssertTrue(scrolledToTop)
    }

    func testKeepsListPositionWhenNotAsked() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var scrolledToTop = false
        repository.listScrollUpExecuted
            .subscribe(onNext: { _ in scrolledToTop = true })
            .disposed(by: disposeBag)

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertFalse(scrolledToTop)
    }

    //取りに行かなかった回に先頭へ戻すと、新着が1件も増えていないのに
    //見ていた位置を失う。戻す回と戻さない回を同じテストへ混ぜているのは、
    //そもそも一度も戻らない作りになっていても通るテストにしないため
    func testDoesNotScrollListToTopWhenFetchIsSkipped() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var scrollUpCount = 0
        repository.listScrollUpExecuted
            .subscribe(onNext: { _ in scrollUpCount += 1 })
            .disposed(by: disposeBag)

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: true) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: true) { }

        XCTAssertEqual(scrollUpCount, 1)
    }

    //v1.1のホームタイムラインは2026年に廃止されている。取得先が移ったことと、
    //何件ぶん支払うかを、URLの一致で固定しておく
    func testFetchesTimelineFromV2Endpoint() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        let request = xAuthClient.executedRequests.first
        XCTAssertEqual(request?.url?.absoluteString,
                       "https://api.x.com/2/users/1568466609035161600/timelines/reverse_chronological"
                        + "?max_results=10"
                        + "&tweet.fields=created_at,author_id"
                        + "&expansions=author_id"
                        + "&user.fields=name,username,profile_image_url")
        XCTAssertEqual(request?.httpMethod, "GET")
    }

    //v2はツイートと投稿者を別の場所へ返すため、突き合わせて初めて
    //一覧の1行が揃う。v1.1では1件の中に投稿者が入っていた
    func testComposesNyanNyanFromPostAndItsAuthor() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var received: [NyanNyan]? = nil

        repository.nyanNyanStatuses
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(received?.count, 1)
        XCTAssertEqual(received?.first?.id, "2093888122887221687")
        XCTAssertEqual(received?.first?.userName, "nishik")
        XCTAssertEqual(received?.first?.userId, "nishik75")
        XCTAssertEqual(received?.first?.ningengo, "28日は、ちょーいい日で、めっちゃ笑って、水飲んで寝た")
        //時刻の言い回しをOSが決めるため、読めたかどうかだけを見る。
        //言い回しを固定すると、端末の言語でも、時が経つだけでも落ちる
        XCTAssertNotEqual(received?.first?.nyanedAt, "秘密")
    }

    //高解像度版へ読み替える処理がUserへ1本化されたことを確かめる。
    //v1.1の頃は同じ書き換えがStatusの中にも居た
    func testReadsAuthorImageAtFineResolution() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var received: [NyanNyan]? = nil

        repository.nyanNyanStatuses
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(received?.first?.profileUrl,
                       "https://pbs.twimg.com/profile_images/1568466676425039874/vCcKwevh.png")
    }

    //既定値で埋めると、名前の欄がにゃんにゃ先生で埋まり、先生が言っていない
    //ことを言ったことになる。出せないものは出さない。
    //引き当てられる投稿を同じ応答へ混ぜているのは、空になったことだけを見ると
    //「落とした」のか「応答を読めなかった」のか区別がつかず、
    //取得そのものが壊れていても通るテストになるため
    func testDropsOnlyThePostWhoseAuthorIsMissing() {
        let halfAuthorlessJson = """
            {
                "data": [
                    {
                        "created_at": "2019-12-15T12:00:00.000Z",
                        "id": "2093888122887221687",
                        "text": "28日は、ちょーいい日で、めっちゃ笑って、水飲んで寝た",
                        "author_id": "9999999999999999999"
                    },
                    {
                        "created_at": "2019-12-15T12:00:00.000Z",
                        "id": "2093888122887221688",
                        "text": "にゃーん🐾",
                        "author_id": "1568466609035161600"
                    }
                ],
                "includes": {
                    "users": [
                        {
                            "id": "1568466609035161600",
                            "name": "nishik",
                            "username": "nishik75"
                        }
                    ]
                }
            }
            """
        xAuthClient.requestResult = .success(Data(halfAuthorlessJson.utf8))
        var received: [NyanNyan]? = nil

        repository.nyanNyanStatuses
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(received?.count, 1)
        XCTAssertEqual(received?.first?.id, "2093888122887221688")
        XCTAssertEqual(received?.first?.userName, "nishik")
    }

    //未ログインでXを叩かないのは、通らない要求であるうえ、読み取りが
    //取得したツイート1件ごとの課金であるため
    func testShowsSenseiWithoutAskingXWhenNotLoggedIn() {
        userDefaultsConnector.records.removeValue(forKey: "user_id")
        var received: [NyanNyan]? = nil

        repository.nyanNyanStatuses
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertTrue(xAuthClient.executedRequests.isEmpty)
        XCTAssertEqual(received?.first?.userName, R.string.stringValues.default_user_name())
    }

    //v2移行で取得が同期から非同期になった。終わりを告げるのが応答より先だと、
    //画面は取得中のまま次の操作を受け付ける
    func testNotifiesFinishedOnlyAfterXAnswers() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        xAuthClient.holdsResponse = true
        var finished = false

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { finished = true }
        XCTAssertFalse(finished)

        xAuthClient.deliverHeldResponse()
        XCTAssertTrue(finished)
    }

    //知らせないままだと、画面が終わりを待ち続けてインジケータが回り続ける
    func testNotifiesFinishedWhenFetchFails() {
        xAuthClient.requestResult = .failure(.rateLimited)
        var finished = false

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { finished = true }

        XCTAssertTrue(finished)
    }

    //読めなかったことを空の画面として見せると、ねこさんが居なくなったように見える
    func testKeepsNekosanOnScreenWhenFetchFails() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var received: [NyanNyan]? = nil

        repository.nyanNyanStatuses
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        xAuthClient.requestResult = .failure(.serverError)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(received?.first?.userName, "nishik")
    }

    //投稿欄へ返すのは利用者が打った猫語。Xが返した本文には
    //ハッシュタグ設定が足されており、打った内容と一致しない
    func testNotifiesNekogoTheUserTyped() {
        xAuthClient.requestResult = .success(Data(postedTweetJson.utf8))
        var received: String? = nil

        repository.postedStatus
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.post(nekogo: "にゃーん🐾")

        XCTAssertEqual(received, "にゃーん🐾")
    }

    //間隔を空けずに取り直せると、アプリを開き直すだけで支払いが積み上がる。
    //1回目を同じテストに含めているのは、要求が0件であることだけを見ると、
    //取得そのものが壊れていても通るため
    func testSkipsSecondFetchWhileCooldownHasNotPassed() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //間隔が明けても取りに行かないと、タイムラインが二度と更新されない
    func testFetchesAgainOnceCooldownHasPassed() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        userDefaultsConnector.records["timeline_fetched_at"] =
            String(Date(timeIntervalSinceNow: -1800).timeIntervalSince1970)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 2)
    }

    //求めた側で間隔が変わらないと、引っ張って更新したのに何も起きない時間が
    //30分続き、壊れているように見える
    func testAppliesShorterCooldownToWhatTheUserAsked() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800,
                                       "user_cooldown_seconds": 60]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        userDefaultsConnector.records["timeline_fetched_at"] =
            String(Date(timeIntervalSinceNow: -120).timeIntervalSince1970)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 2)
    }

    //アプリを更新せずに止められることが、支払いに対する最後の手当てになる。
    //止まった状態と動く状態を同じテストへ混ぜているのは、要求が0件である
    //ことだけを見ると、別の理由で止まっていても通るため
    func testStopsAskingXWhenTurnedOffRemotely() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        firebaseClient.configRecord = ["enabled": false]
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }
        firebaseClient.configRecord = ["enabled": true, "user_cooldown_seconds": 0]
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //取得件数が支払い額を決めるため、遠隔で配った値がURLへ届くことを固定しておく
    func testAsksForTheNumberOfPostsGivenRemotely() {
        firebaseClient.configRecord = ["count": 5, "user_cooldown_seconds": 0]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertTrue(xAuthClient.executedRequests.first?.url?.absoluteString
            .contains("max_results=5") ?? false)
    }

    //遠隔の値をそのまま渡すと、桁を打ち間違えただけで請求が跳ねる
    func testAsksForNoMorePostsThanTheCeiling() {
        firebaseClient.configRecord = ["count": 1000, "user_cooldown_seconds": 0]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertTrue(xAuthClient.executedRequests.first?.url?.absoluteString
            .contains("max_results=20") ?? false)
    }

    //Xの応答を待っている間に届いた2度目を止めるのは、1回の操作のつもりで
    //2回ぶんの支払いになるため。応答が返ってから時刻を残す作りでは、
    //2度目が同じ「まだ取っていない」状態を見てしまう
    func testSkipsFetchWhileAnotherFetchIsWaitingForX() {
        firebaseClient.configRecord = ["user_cooldown_seconds": 60]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        xAuthClient.holdsResponse = true

        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //読めなかった回で間隔を始めると、一覧が古いまま次の取得まで待たされる。
    //先に1回取れた状態にしてから試すのは、手元に何も無いうちは間隔を当てない
    //扱いのため、空のままだと時刻を見ていなくても取りに行けてしまうため
    func testDoesNotStartCooldownWhenXDoesNotAnswer() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        userDefaultsConnector.records["timeline_fetched_at"] =
            String(Date(timeIntervalSinceNow: -1800).timeIntervalSince1970)
        xAuthClient.requestResult = .failure(.serverError)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 3)
    }

    //一覧を端末へ保存していないため、起動し直した直後は手元に何も無い。
    //そこへ間隔を当てると、開き直すたびに空の画面が出る。
    //2回目は止まることを同じテストへ混ぜているのは、間隔そのものが
    //効かなくなっていても通るテストにしないため
    func testFetchesOnTheFirstTryAfterLaunchAndStopsAfterThat() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        userDefaultsConnector.records["timeline_fetched_at"] =
            String(Date().timeIntervalSince1970)
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //取れても0件なら一覧は手元のまま。中身が変わっていないのに先頭へ戻すと、
    //見ていた位置だけを失う。入れ替わる回を同じテストへ混ぜているのは、
    //そもそも一度も戻らない作りになっていても通るテストにしないため
    func testDoesNotScrollListToTopWhenTheAnswerCameBackEmpty() {
        firebaseClient.configRecord = ["user_cooldown_seconds": 0]
        var scrollUpCount = 0
        repository.listScrollUpExecuted
            .subscribe(onNext: { _ in scrollUpCount += 1 })
            .disposed(by: disposeBag)

        xAuthClient.requestResult = .success(Data("{\"data\": []}".utf8))
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: true) { }
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: true) { }

        XCTAssertEqual(scrollUpCount, 1)
    }

    //決まりごとの応答を待っている間に届いた2度目も止める。Xへ要求を出してから
    //取得中とみなす作りでは、2度目が待ち時間のうちに通り抜け、2回ぶんの支払いになる
    func testSkipsFetchWhileAnotherFetchIsWaitingForThePolicy() {
        firebaseClient.holdsConfig = true
        xAuthClient.holdsResponse = true

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        firebaseClient.deliverHeldConfig()

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //取得中は決まりごとを読んでも使い道が無く、連打のぶんだけ空振りの
    //問い合わせが増える
    func testDoesNotReadPolicyWhileAnotherFetchIsWaitingForX() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        xAuthClient.holdsResponse = true

        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertEqual(firebaseClient.readKeys.count, 1)
    }

    //空の応答でも間隔を当てるのは、誰もフォローしていない利用者や、応答を
    //読めない利用者では一覧が空のままになり、手元が空かどうかで判断すると
    //タブを触るたびに何度でも取りに行けてしまうため
    func testStopsFetchingAfterTheAnswerCameBackEmpty() {
        firebaseClient.configRecord = ["user_cooldown_seconds": 60]
        xAuthClient.requestResult = .success(Data("{\"data\": []}".utf8))

        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //読めない応答でも同じにする。デコードが落ちると一覧は空のままになるため、
    //空の応答と同じ抜け道が開く
    func testStopsFetchingAfterTheAnswerWasUnreadable() {
        firebaseClient.configRecord = ["user_cooldown_seconds": 60]
        xAuthClient.requestResult = .success(Data("にゃーん".utf8))

        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //投稿してくれた人には、そのにゃんごをすぐ見せたい。間隔を当てると、
    //投稿できたのに一覧へ出てこない
    func testFetchesRightAfterTheUserPosted() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .ownPost, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 2)
    }

    //方針が返らないと取得の判断にも入れず、終わりを知らせられないまま
    //インジケータが回り続ける。時間切れで既定値へ進むことを確かめる
    func testFetchesWithItsOwnValuesWhenThePolicyNeverArrives() {
        firebaseClient.holdsConfig = true
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        let finished = expectation(description: "取得の終わりが知らされる")

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { finished.fulfill() }

        wait(for: [finished], timeout: responseWaitLimit)
        XCTAssertEqual(xAuthClient.executedRequests.count, 1)
    }

    //ログインした直後に並んでいるのはログインする前の一覧。間隔を当てると、
    //本人ではない一覧を見せたまま待たせることになる
    func testFetchesRightAfterTheAccountChanged() {
        firebaseClient.configRecord = ["app_cooldown_seconds": 1800]
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }
        repository.refreshTimeline(requestedBy: .accountChange, scrollingToTop: false) { }

        XCTAssertEqual(xAuthClient.executedRequests.count, 2)
    }

    //知らせないままだと、画面が終わりを待ち続けてインジケータが回り続ける
    func testNotifiesFinishedWhenFetchIsSkipped() {
        firebaseClient.configRecord = ["enabled": false]
        var finished = false

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { finished = true }

        XCTAssertTrue(finished)
    }

    //取りに行かなかったことを空の画面として見せると、ねこさんが居なくなったように見える
    func testKeepsNekosanOnScreenWhenFetchIsSkipped() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        var received: [NyanNyan]? = nil

        repository.nyanNyanStatuses
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        firebaseClient.configRecord = ["enabled": false]
        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertEqual(received?.first?.userName, "nishik")
    }

    //未ログインでFirestoreまで読みに行かないのは、読んでも使い道が無く、
    //にゃんにゃ先生が出るまでの待ち時間が伸びるだけのため
    func testDoesNotReadPolicyWhenNotLoggedIn() {
        userDefaultsConnector.records.removeValue(forKey: "user_id")

        repository.refreshTimeline(requestedBy: .app, scrollingToTop: false) { }

        XCTAssertTrue(firebaseClient.readKeys.isEmpty)
    }

    //失敗をnilで伝える。本文を流すと、画面は獲得していないポイント額を
    //「獲得した」と告げ、表示とFirestoreの値が食い違う
    func testNotifiesNothingWhenPostFails() {
        xAuthClient.requestResult = .failure(.forbidden)
        var received: String? = "初期値のまま流れてこないことを見分けるための値"

        repository.postedStatus
            .subscribe(onNext: { received = $0 })
            .disposed(by: disposeBag)
        repository.post(nekogo: "にゃーん🐾")

        XCTAssertNil(received)
    }

    //取得中に届いた2度目は、取りに行かずにその場で終わる。その終わりで消すと、
    //1度目がまだ待っているのに、読み込みが済んだように見える
    func testKeepsLoadingWhenAskedAgainWhileFetching() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        xAuthClient.holdsResponse = true
        let viewModel = HomeTimelineViewModel(tweetsRepository: repository,
                                              authRepository: authRepository)
        var isLoading = false
        viewModel.isLoading
            .subscribe(onNext: { isLoading = $0 })
            .disposed(by: disposeBag)

        viewModel.refresh()
        MainViewModel(tweetsRepository: repository).refreshTimeline()
        XCTAssertTrue(isLoading)

        xAuthClient.deliverHeldResponse()
        XCTAssertFalse(isLoading)
    }

    //投稿の終わりで消すと、まだ待っている取得まで済んだように見える
    func testKeepsLoadingWhenPostFinishesWhileFetching() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        xAuthClient.holdsResponse = true
        let viewModel = HomeTimelineViewModel(tweetsRepository: repository,
                                              authRepository: authRepository)
        var isLoading = false
        viewModel.isLoading
            .subscribe(onNext: { isLoading = $0 })
            .disposed(by: disposeBag)

        viewModel.refresh()
        xAuthClient.holdsResponse = false
        repository.post(nekogo: "にゃーん🐾")
        XCTAssertTrue(isLoading)

        xAuthClient.deliverHeldResponse()
        XCTAssertFalse(isLoading)
    }

    //引っ張った側のインジケータが既に回っているため、中央まで回すと2つ出る。
    //引っ張っていない回も同じテストで見ているのは、一度も回らない作りに
    //なっていても通るテストにしないため
    func testShowsNoCenterLoadingOnlyWhilePulling() {
        xAuthClient.requestResult = .success(Data(timelineJson.utf8))
        xAuthClient.holdsResponse = true
        let viewModel = HomeTimelineViewModel(tweetsRepository: repository,
                                              authRepository: authRepository)
        var isLoading = false
        var pullFinished = false
        viewModel.isLoading
            .subscribe(onNext: { isLoading = $0 })
            .disposed(by: disposeBag)

        viewModel.refreshByPull { pullFinished = true }
        XCTAssertFalse(isLoading)
        XCTAssertFalse(pullFinished)
        xAuthClient.deliverHeldResponse()
        XCTAssertTrue(pullFinished)

        viewModel.refresh()
        XCTAssertTrue(isLoading)
    }

    //失敗しても下ろす。下ろさないと、起動し直すまで回ったままになる
    func testShowsLoadingUntilPostFails() {
        xAuthClient.requestResult = .failure(.serverError)
        xAuthClient.holdsResponse = true
        let viewModel = HomeTimelineViewModel(tweetsRepository: repository,
                                              authRepository: authRepository)
        var isLoading = false
        viewModel.isLoading
            .subscribe(onNext: { isLoading = $0 })
            .disposed(by: disposeBag)

        repository.post(nekogo: "にゃーん🐾")
        XCTAssertTrue(isLoading)

        xAuthClient.deliverHeldResponse()
        XCTAssertFalse(isLoading)
    }
}

private class StubXAuthClient: BaseXAuthClient {
    var requestResult: Result<Data, ApiError> = .failure(.noResponse)
    var executedRequests: [URLRequest] = []
    //応答を手元で止められるようにしているのは、v2移行で取得が同期から
    //非同期になり、「いつ終わったことになるか」が初めて意味を持つため
    var holdsResponse = false
    private var heldObservers: [AnyObserver<Result<Data, ApiError>>] = []

    func authorize(presenter: AuthorizationSheetPresenter, completion: @escaping ((Bool) -> Void)) {
        completion(true)
    }

    func executeAuthorizedRequest(urlRequest: URLRequest) -> Observable<Result<Data, ApiError>> {
        executedRequests.append(urlRequest)
        guard holdsResponse else { return Observable<Result<Data, ApiError>>.just(requestResult) }
        return Observable<Result<Data, ApiError>>.create { [weak self] observer in
            self?.heldObservers.append(observer)
            return Disposables.create()
        }
    }

    func deliverHeldResponse() {
        let observers = heldObservers
        heldObservers = []
        observers.forEach {
            $0.onNext(requestResult)
            $0.onCompleted()
        }
    }

    func resumeAuthorization(with url: URL) -> Bool {
        return false
    }

    func revokeSession() -> Observable<Bool> {
        return Observable<Bool>.just(true)
    }

    func discardSession() { }

    func hasAuthorizedSession() -> Bool {
        return true
    }
}

private class StubAuthRepository: BaseAuthRepository {
    var postedTexts: [String] = []

    let currentAccount: Observable<Account> = Observable<Account>.empty()
    let currentNyanNyanAccount: Observable<NyanNyanUser> = Observable<NyanNyanUser>.empty()
    var isLoggedIn: Observable<Bool>? = nil
    var logoutSucceeded: Observable<Bool>? = nil
    let isLoggingOut: Observable<Bool> = Observable<Bool>.just(false)

    func reloadAccount() { }

    func updateNyanNyanAccount(postedText: String) {
        postedTexts.append(postedText)
    }

    func beginAuthorization(presenter: AuthorizationSheetPresenter,
                            modelUpdateLogic: @escaping (() -> Void)) { }

    func resumeAuthorization(with url: URL) -> Bool {
        return false
    }

    func authAppUser() { }

    func invalidateAccountInfo(modelUpdateLogic: @escaping (() -> Void)) -> Observable<Bool> {
        return Observable<Bool>.just(true)
    }

    func getLoggedInStatus() -> Bool {
        return true
    }

    func useMultiplierValue(completion: @escaping ((Int) -> Void)) {
        completion(1)
    }
}

private class StubFirebaseClient: BaseFirebaseClient {
    //間隔を0で配るのは、取得そのものを確かめるテストが、間隔の都合で2回目を
    //飛ばされると、止まった理由を取り違えたまま緑になるため
    var configRecord: [String: Any]? = ["app_cooldown_seconds": 0,
                                        "user_cooldown_seconds": 0]
    //返さないままにできるようにしているのは、方針を待ち続ける経路が
    //実際に時間切れへ落ちることを確かめるため
    var holdsConfig = false
    private var heldObservers: [AnyObserver<[String: Any]?>] = []
    private(set) var readKeys: [String] = []

    func authAnonymously() -> Observable<String> {
        return Observable<String>.empty()
    }

    func createData(dbName: String,
                    key: String,
                    data: [String: Any],
                    completionHandler: @escaping ((Error?) -> Void)) { }

    func readDatabase(dbName: String,
                      key: String,
                      completionHandler: @escaping ((DocumentSnapshot?, Error?) -> Void)) -> Observable<[String: Any]?> {
        readKeys.append(key)
        guard holdsConfig else { return Observable<[String: Any]?>.just(configRecord) }
        return Observable<[String: Any]?>.create { [weak self] observer in
            self?.heldObservers.append(observer)
            return Disposables.create()
        }
    }

    func deliverHeldConfig() {
        let observers = heldObservers
        heldObservers = []
        observers.forEach { $0.onNext(configRecord) }
    }
}

private class StubUserDefaultsConnector: BaseUserDefaultsConnector {
    var records: [String: String]

    init(records: [String: String] = [:]) {
        self.records = records
    }

    func registerString(key: String, value: String) {
        records[key] = value
    }

    func getString(withKey key: String) -> String? {
        return records[key]
    }

    func isRegistered(withKey key: String) -> Bool {
        return records[key] != nil
    }

    func deleteRecord(forKey key: String) {
        records.removeValue(forKey: key)
    }
}
