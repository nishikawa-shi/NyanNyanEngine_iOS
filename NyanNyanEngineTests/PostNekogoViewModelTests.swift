//
//  PostNekogoViewModelTests.swift
//  NyanNyanEngineTests
//
//  Created by Tetsuya Nishikawa on 2026/09/22.
//  Copyright © 2026 Tetsuya Nishikawa. All rights reserved.
//

import XCTest
import RxSwift
import RxRelay
@testable import NyanNyanEngine

class PostNekogoViewModelTests: XCTestCase {

    private var tweetsRepository: StubTweetsRepository!
    private var viewModel: PostNekogoViewModel!
    private var disposeBag = DisposeBag()

    override func setUp() {
        super.setUp()
        tweetsRepository = StubTweetsRepository()
        disposeBag = DisposeBag()
        viewModel = PostNekogoViewModel(tweetsRepository: tweetsRepository,
                                        authRepository: StubAuthRepository(),
                                        loadingStatusRepository: StubLoadingStatusRepository())
    }

    //投稿は1回ごとに支払いが決まっているため、連打がそのまま支払い額に乗る
    func testAsksForOnlyOnePostWhenTappedTwice() {
        viewModel.changeOriginalText(to: "にゃーん🐾")

        viewModel.post(nekogo: "にゃーん🐾")
        viewModel.post(nekogo: "にゃーん🐾")

        XCTAssertEqual(tweetsRepository.postedNekogos, ["にゃーん🐾"])
    }

    //押せる状態と押せない状態を同じテストで見ているのは、押せないことだけを
    //確かめると、そもそも一度も押せない作りになっていても通るため
    func testShowsTheButtonAsDisabledWhilePosting() {
        var allowed: [Bool] = []
        viewModel.allowTweet
            .subscribe(onNext: { allowed.append($0) })
            .disposed(by: disposeBag)

        viewModel.changeOriginalText(to: "にゃーん🐾")
        viewModel.post(nekogo: "にゃーん🐾")

        XCTAssertEqual(allowed, [false, true, false])
    }

    //投稿中に本文を打ち替えられると、本文の側の判定だけで押せる状態へ戻る。
    //戻ってしまうと、1回の投稿のつもりで2回ぶん支払う
    func testKeepsTheButtonDisabledWhenTextChangesWhilePosting() {
        var allowed = true
        viewModel.allowTweet
            .subscribe(onNext: { allowed = $0 })
            .disposed(by: disposeBag)

        viewModel.changeOriginalText(to: "にゃーん🐾")
        viewModel.post(nekogo: "にゃーん🐾")
        viewModel.changeOriginalText(to: "にゃんにゃん🐾")

        XCTAssertFalse(allowed)
    }

    //案内文のままを弾くことは投稿の可否そのものであり、連打を止めた副作用で
    //通るようになっていないことを見ておく
    func testDoesNotAllowPostingTheGuideText() {
        var allowed = true
        viewModel.allowTweet
            .subscribe(onNext: { allowed = $0 })
            .disposed(by: disposeBag)

        viewModel.changeOriginalText(to: R.string.stringValues.default_post_original_text())

        XCTAssertFalse(allowed)
    }

    //案内文は投稿できなくても猫語にはする。画面を開いた時点で、
    //打った文章がどう変わるのかを見せているため
    func testShowsNekogoOfTheGuideText() {
        let guideText = R.string.stringValues.default_post_original_text()
        var shown: String?
        viewModel.nekogoText
            .subscribe(onNext: { shown = $0 })
            .disposed(by: disposeBag)

        viewModel.changeOriginalText(to: guideText)

        XCTAssertEqual(shown, Nekosan().createNekogo(sourceStr: guideText))
    }
}

private class StubTweetsRepository: BaseTweetsRepository {
    private(set) var postedNekogos: [String] = []

    let nyanNyanStatuses: Observable<[NyanNyan]?> = Observable<[NyanNyan]?>.empty()
    let postedStatus: Observable<String?> = Observable<String?>.empty()
    let listScrollUpExecuted: Observable<Bool> = Observable<Bool>.empty()

    func refreshTimeline(requestedBy requester: NyanNyanTimelinePolicy.Requester,
                         scrollingToTop: Bool,
                         notifying notifyFinished: @escaping (() -> Void)) { }

    func toggleNekogo(at indexPath: IndexPath) { }

    func post(nekogo: String) {
        postedNekogos.append(nekogo)
    }
}

private class StubAuthRepository: BaseAuthRepository {
    let currentAccount: Observable<Account> = Observable<Account>.empty()
    let currentNyanNyanAccount: Observable<NyanNyanUser> = Observable<NyanNyanUser>.empty()
    var isLoggedIn: Observable<Bool>? = nil
    var logoutSucceeded: Observable<Bool>? = nil

    func reloadAccount() { }

    func updateNyanNyanAccount(postedText: String) { }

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

private class StubLoadingStatusRepository: BaseLoadingStatusRepository {
    let isLoading: Observable<Bool> = Observable<Bool>.empty()
    let loadingStatusChangedTo: AnyObserver<Bool> = AnyObserver<Bool> { _ in }
}
