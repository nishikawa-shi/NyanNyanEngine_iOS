//
//  AccountViewModel.swift
//  NyanNyanEngine
//
//  Created by Tetsuya Nishikawa on 9/16/19.
//  Copyright © 2019 Tetsuya Nishikawa. All rights reserved.
//

import Foundation
import RxSwift

protocol AccountViewModelInput: AnyObject {
    func logout()
}

protocol AccountViewModelOutput: AnyObject {
    var currentAccount: Observable<Account> { get }
    var currentNyanNyanAccount: Observable<NyanNyanUser> { get }
    var isLoading: Observable<Bool> { get }
    var logoutSucceeded: Observable<Bool>? { get }
}

final class AccountViewModel: AccountViewModelInput, AccountViewModelOutput {
    private let authRepository: BaseAuthRepository
    private let tweetsRepository: BaseTweetsRepository
    private let disposeBag = DisposeBag()
    
    let currentAccount: Observable<Account>
    let currentNyanNyanAccount: Observable<NyanNyanUser>
    let isLoading: Observable<Bool>
    let logoutSucceeded: Observable<Bool>?
    
    init(authRepository: BaseAuthRepository = AuthRepository.shared,
         tweetsRepository: BaseTweetsRepository = TweetsRepository.shared){
        self.authRepository = authRepository
        self.tweetsRepository = tweetsRepository
        
        self.currentAccount = authRepository.currentAccount
        self.currentNyanNyanAccount = authRepository.currentNyanNyanAccount
        self.isLoading = Observable
            .combineLatest(authRepository.isLoggingOut, tweetsRepository.isFetching) { $0 || $1 }
            .distinctUntilChanged()
        self.logoutSucceeded = authRepository.logoutSucceeded
    }

    func logout() {
        self.authRepository.invalidateAccountInfo() { [weak self] in
            guard let self = self else { return }
            self.authRepository.reloadAccount()

            self.tweetsRepository.refreshTimeline(requestedBy: .accountChange, scrollingToTop: true) { }
        }
        .subscribe()
        .disposed(by: self.disposeBag)
    }
}
