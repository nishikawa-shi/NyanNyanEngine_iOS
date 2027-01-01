//
//  PostNekogoViewModel.swift
//  NyanNyanEngine
//
//  Created by Tetsuya Nishikawa on 2019/05/18.
//  Copyright © 2019 Tetsuya Nishikawa. All rights reserved.
//

import Foundation
import RxSwift
import RxRelay

protocol PostNekogoViewModelInput: AnyObject {
    func changeOriginalText(to originalText: String?)
    func post()
}

protocol PostNekogoViewModelOutput: AnyObject {
    var nekogoText: Observable<String?> { get }
    var allowTweet: Observable<Bool> { get }
    var postSucceeded: Observable<String?> { get }
    var isLoading: Observable<Bool> { get }
}

final class PostNekogoViewModel: PostNekogoViewModelInput, PostNekogoViewModelOutput {
    private let tweetsRepository: BaseTweetsRepository
    private let loadingStatusRepository: BaseLoadingStatusRepository
    private let disposeBag = DisposeBag()

    private let _originalText: BehaviorRelay<String?>
    private let _isPosting: BehaviorRelay<Bool>

    var nekogoText: Observable<String?> {
        return self._originalText.map { $0.map(Nekosan().createNekogo) }
    }
    let allowTweet: Observable<Bool>
    let postSucceeded: Observable<String?>
    let isLoading: Observable<Bool>
    
    init(tweetsRepository: BaseTweetsRepository = TweetsRepository.shared,
         authRepository: BaseAuthRepository = AuthRepository.shared,
         loadingStatusRepository: BaseLoadingStatusRepository = LoadingStatusRepository.shared) {
        self.tweetsRepository = tweetsRepository
        self.loadingStatusRepository = loadingStatusRepository
        
        let _originalText = BehaviorRelay<String?>(value: nil)
        self._originalText = _originalText
        let _isPosting = BehaviorRelay<Bool>(value: false)
        self._isPosting = _isPosting
        self.allowTweet = Observable.combineLatest(_originalText, _isPosting) { originalText, isPosting in
            authRepository.getLoggedInStatus()
                && (originalText?.isPostable ?? false)
                && !isPosting
        }
        self.postSucceeded = tweetsRepository.postedStatus
        self.isLoading = loadingStatusRepository.isLoading
        
        //selfを掴まないのは、購読を保持するのがシングルトンのリポジトリ側であり、
        //掴むと画面を閉じたあともこの画面が投稿へ反応し続けるため。反応するたびに
        //タイムラインを取りに行くので、残った画面の数だけ課金される。
        //掴まなくても購読はこのクラスのDisposeBagに入っており、画面と一緒に畳まれる
        self.tweetsRepository.postedStatus.subscribe(onNext: { postedText in
            //投稿できなかったときは、一覧へ足す自分の投稿が無い。
            //取り直しても支払いが増えるだけになる
            guard postedText != nil else { return }
            loadingStatusRepository
                .loadingStatusChangedTo
                .onNext(true)

            //消灯をこの画面に持たせないのは、投稿が成功すると画面が閉じ、
            //取得が終わる前に解放されるため。取りこぼすと共有のインジケータが
            //回ったままになる
            tweetsRepository.refreshTimeline(requestedBy: .ownPost, scrollingToTop: true) {
                loadingStatusRepository.loadingStatusChangedTo.onNext(false)
            }
        })
        .disposed(by: self.disposeBag)
    }

    func changeOriginalText(to originalText: String?) {
        guard let originalText = originalText else { return }
        self._originalText.accept(originalText)
    }

    //2度目をここで落とすのは、ボタンの見た目は画面が決めることで、
    //支払いが2回ぶんになるかどうかを画面の実装に委ねられないため。
    //押せる状態へ戻す処理を置いていないのは、応答が届くと画面が閉じるため
    func post() {
        guard let originalText = self._originalText.value, !self._isPosting.value else { return }
        self._isPosting.accept(true)
        self.loadingStatusRepository.loadingStatusChangedTo.onNext(true)
        self.tweetsRepository.post(nekogo: Nekosan().createNekogo(sourceStr: originalText))
    }
}

//判定の主語を文字列の側に置いているのは、ViewModelのメソッドにすると
//ViewModel自身が有効かを問うているように読めるため
private extension String {
    //案内文のままを弾くのは、まだ何も打っていない状態を打った内容として扱うと、
    //案内文がそのまま猫語になって投稿されるため
    var isPostable: Bool {
        return self != R.string.stringValues.default_post_original_text() && !self.isEmpty
    }
}
