//
//  MainViewModel.swift
//  NyanNyanEngine
//
//  Created by Tetsuya Nishikawa on 10/8/19.
//  Copyright © 2019 Tetsuya Nishikawa. All rights reserved.
//


import Foundation
import RxSwift

protocol MainViewModelInput: AnyObject {
    func refreshTimeline()
}

protocol MainViewModelOutput: AnyObject {
}

final class MainViewModel: MainViewModelInput, MainViewModelOutput {
    private let tweetsRepository: BaseTweetsRepository
    
    init(tweetsRepository: BaseTweetsRepository = TweetsRepository.shared) {
        self.tweetsRepository = tweetsRepository
    }

    //タブを選び直したことをアプリ側の取り直しとして扱うのは、他のタブから
    //戻ったときにも発火し、「更新して」という意思表示とは言い切れないため。
    //取りに行かなくても一覧は手元に残っているので、画面が空になることはない
    func refreshTimeline() {
        self.tweetsRepository.refreshTimeline(requestedBy: .app, scrollingToTop: true) { }
    }
}
