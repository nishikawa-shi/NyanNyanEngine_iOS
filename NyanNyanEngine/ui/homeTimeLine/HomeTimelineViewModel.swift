//
//  HomeTimelineViewModel.swift
//  NyanNyanEngine
//
//  Created by Tetsuya Nishikawa on 2019/04/30.
//  Copyright © 2019 Tetsuya Nishikawa. All rights reserved.
//

import Foundation
import RxSwift
import RxRelay

protocol HomeTimelineViewModelInput: AnyObject {
    //提示元を受け取るのは、認可シートを出すのに提示元の画面が要るため
    func beginAuthorization(presenter: AuthorizationSheetPresenter)
    func refresh()
    //引っ張って更新だけが「終わったこと」を受け取るのは、止める部品が
    //画面ごとに違い、いつ止めるかを決められるのが画面の側だけのため
    func refreshByPull(notifying notifyFinished: @escaping (() -> Void))
    func toggleNekogo(at indexPath: IndexPath)
    func useMultiplierValue(completion: @escaping ((Int)->Void))
}

protocol HomeTimelineViewModelOutput: AnyObject {
    var nyanNyanStatuses: Observable<[NyanNyan]?> { get }
    var listScrollUpExecuted: Observable<Bool> { get }
    var currentAccount: Observable<Account> { get }
    var isLoading: Observable<Bool> { get }
    var isLoggedIn: Observable<Bool>? { get }
    var postSucceeded: Observable<String?> { get }
}

final class HomeTimelineViewModel: HomeTimelineViewModelInput, HomeTimelineViewModelOutput {
    private let tweetsRepository: BaseTweetsRepository
    private let authRepository: BaseAuthRepository
    private let disposeBag = DisposeBag()

    private let _isPulling: BehaviorRelay<Bool>

    let currentAccount: Observable<Account>
    let nyanNyanStatuses: Observable<[NyanNyan]?>
    let listScrollUpExecuted: Observable<Bool>
    let isLoading: Observable<Bool>
    let isLoggedIn: Observable<Bool>?
    let postSucceeded: Observable<String?>

    init(tweetsRepository: BaseTweetsRepository = TweetsRepository.shared,
         authRepository: BaseAuthRepository = AuthRepository.shared) {
        self.tweetsRepository = tweetsRepository
        self.authRepository = authRepository

        self.currentAccount = authRepository.currentAccount
        self.nyanNyanStatuses = tweetsRepository.nyanNyanStatuses
        self.listScrollUpExecuted = tweetsRepository.listScrollUpExecuted
        let _isPulling = BehaviorRelay<Bool>(value: false)
        self._isPulling = _isPulling
        //引っ張って更新の間を除くのは、引っ張った側のインジケータが既に回っており、
        //除かないと同じ取得に2つのインジケータが出るため
        self.isLoading = Observable
            .combineLatest(tweetsRepository.isFetching,
                           tweetsRepository.isPosting,
                           _isPulling) { isFetching, isPosting, isPulling in
                            (isFetching && !isPulling) || isPosting
            }
            .distinctUntilChanged()
        self.isLoggedIn = authRepository.isLoggedIn
        self.postSucceeded = tweetsRepository.postedStatus.map {
            guard let text = $0 else { return nil }
            return [text, R.string.stringValues.post_original_text()].joined()
        }
    }

    func beginAuthorization(presenter: AuthorizationSheetPresenter) {
        self.authRepository.beginAuthorization(presenter: presenter) { [weak self] in
            //ログイン直後の更新をボタン更新と同じ経路へ載せるのは、アカウントと
            //タイムラインの取り直しが既に揃っているため。
            //求めた側だけ分けているのは、手元に並んでいるのがログインする前の
            //一覧で、間隔を当てると本人ではない一覧を見せたまま待たせるため
            self?.refresh(requestedBy: .accountChange)
        }
    }

    func refresh() {
        self.refresh(requestedBy: .app)
    }

    private func refresh(requestedBy requester: NyanNyanTimelinePolicy.Requester) {
        self.authRepository.reloadAccount()
        self.tweetsRepository.refreshTimeline(requestedBy: requester, scrollingToTop: true) { }
    }

    func refreshByPull(notifying notifyFinished: @escaping (() -> Void)) {
        self._isPulling.accept(true)
        self.authRepository.reloadAccount()
        self.tweetsRepository.refreshTimeline(requestedBy: .user, scrollingToTop: false) { [weak self] in
            self?._isPulling.accept(false)
            notifyFinished()
        }
    }

    func toggleNekogo(at indexPath: IndexPath) {
        self.tweetsRepository.toggleNekogo(at: indexPath)
    }

    func useMultiplierValue(completion: @escaping ((Int) -> Void)) {
        self.authRepository.useMultiplierValue(completion: completion)
    }
}
