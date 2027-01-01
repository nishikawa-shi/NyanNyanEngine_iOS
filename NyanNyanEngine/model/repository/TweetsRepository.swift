//
//  HomeTimelineRepository.swift
//  NyanNyanEngine
//
//  Created by Tetsuya Nishikawa on 2019/05/01.
//  Copyright © 2019 Tetsuya Nishikawa. All rights reserved.
//

import Foundation
import RxSwift
import RxRelay

protocol BaseTweetsRepository: AnyObject {
    var nyanNyanStatuses: Observable<[NyanNyan]?> { get }
    var postedStatus: Observable<String?> { get }
    var listScrollUpExecuted: Observable<Bool>{ get }
    var isFetching: Observable<Bool> { get }
    var isPosting: Observable<Bool> { get }
    //終わったことを知らせる手段を受け取るのは、止めるべき部品を知っているのが
    //画面の側で、model層が画面部品の型を知る理由がないため。
    //求めた側を受け取るのは、待たせてよい長さが、何をきっかけに求められたかで
    //変わるため。手元の一覧が古くなったことが分かっているきっかけでは待たせない
    func refreshTimeline(requestedBy requester: NyanNyanTimelinePolicy.Requester,
                         scrollingToTop: Bool,
                         notifying notifyFinished: @escaping (() -> Void))
    func toggleNekogo(at indexPath: IndexPath)
    func post(nekogo: String)
}

class TweetsRepository: BaseTweetsRepository {
    static let shared = TweetsRepository()

    private let disposeBag = DisposeBag()
    private let userDefaultsConnector: BaseUserDefaultsConnector
    private let xAuthClient: BaseXAuthClient
    private let authRepository: BaseAuthRepository
    private let firebaseClient: BaseFirebaseClient
    //長さを外から渡せるようにしているのは、時間切れで既定値へ進む道を
    //テストが数十ミリ秒で通れるようにするため
    private let policyReadTimeout: RxTimeInterval

    private let _statuses: BehaviorRelay<[NyanNyan]?>
    //取得中かを最後に取れた時刻と別に持つのは、起動後の1回目には間隔を
    //当てない扱いのため、時刻だけでは起動直後の連打を見分けられないため
    private let _isFetching: BehaviorRelay<Bool>
    //起動後に取りに行ったかを端末へ残さないのは、残すと起動を跨いで
    //「もう取った」ことになり、開き直した利用者が空の画面を見るため
    private let _hasFetchedSinceLaunch: BehaviorRelay<Bool>
    private let _isPosting: BehaviorRelay<Bool>
    private let _listScrollUpExecuted: PublishRelay<Bool>
    private let _refreshRequested: PublishRelay<(NyanNyanTimelinePolicy.Requester, Bool, () -> Void)>
    private let _postRequested: PublishRelay<String>

    let nyanNyanStatuses: Observable<[NyanNyan]?>
    let postedStatus: Observable<String?>
    let listScrollUpExecuted: Observable<Bool>
    let isFetching: Observable<Bool>
    let isPosting: Observable<Bool>

    //private init にしていないのは、テストが XAuthClient と AuthRepository を差し替えるため
    init(userDefaultsConnector: BaseUserDefaultsConnector = UserDefaultsConnector.shared,
         xAuthClient: BaseXAuthClient = XAuthClient.shared,
         authRepository: BaseAuthRepository = AuthRepository.shared,
         firebaseClient: BaseFirebaseClient = FirebaseClient.shared,
         policyReadTimeout: RxTimeInterval = .seconds(10)) {
        self.userDefaultsConnector = userDefaultsConnector
        self.xAuthClient = xAuthClient
        self.authRepository = authRepository
        self.firebaseClient = firebaseClient
        self.policyReadTimeout = policyReadTimeout

        let _statuses = BehaviorRelay<[NyanNyan]?>(value: nil)
        self._statuses = _statuses
        self.nyanNyanStatuses = _statuses.asObservable()

        self._isFetching = BehaviorRelay<Bool>(value: false)
        self.isFetching = _isFetching.asObservable()
        self._hasFetchedSinceLaunch = BehaviorRelay<Bool>(value: false)

        self._isPosting = BehaviorRelay<Bool>(value: false)
        self.isPosting = _isPosting.asObservable()

        let _postedStatus = PublishRelay<String?>()
        self.postedStatus = _postedStatus.asObservable()

        let _listScrollUpExecuted = PublishRelay<Bool>()
        self._listScrollUpExecuted = _listScrollUpExecuted
        self.listScrollUpExecuted = _listScrollUpExecuted.asObservable()

        //要求をいったんRelayへ預けてから購読を1本だけ張るのは、要求のたびに
        //購読を作ると、このクラスがシングルトンでDisposeBagが解放されないため、
        //完了した購読が起動中ずっと積み上がるため
        let _refreshRequested = PublishRelay<(NyanNyanTimelinePolicy.Requester, Bool, () -> Void)>()
        self._refreshRequested = _refreshRequested
        let _postRequested = PublishRelay<String>()
        self._postRequested = _postRequested

        _refreshRequested
            .flatMap { [weak self] requester, scrollingToTop, notifyFinished -> Observable<([NyanNyan]?, Bool)> in
                //取得を始められないときにも知らせるのは、知らせないままだと
                //画面が終わりを待ち続け、インジケータが回ったままになるため
                guard let self = self else {
                    notifyFinished()
                    return Observable<([NyanNyan]?, Bool)>.empty()
                }
                return self.getHomeTimeLine(requestedBy: requester)
                    .do(onNext: { _ in notifyFinished() })
                    .map { ($0, scrollingToTop) }
            }
            //一覧が入れ替わった回だけ先頭へ戻すのは、中身が変わっていないのに
            //戻すと、見ていた位置だけを失うため。入れ替えの条件と同じ式で
            //見ているのは、片方だけ直すと一覧と位置がずれるため
            .do(onNext: { fetchedStatuses, scrollingToTop in
                guard scrollingToTop, !(fetchedStatuses ?? []).isEmpty else { return }
                _listScrollUpExecuted.accept(true)
            })
            //読めなかったときに手元の一覧を残すのは、取得できなかったことを
            //空の画面として見せると、ねこさんが居なくなったように見えるため
            .map { fetchedStatuses, _ -> [NyanNyan] in
                guard let fetchedStatuses = fetchedStatuses,
                    !fetchedStatuses.isEmpty else { return _statuses.value ?? [] }
                return fetchedStatuses
            }
            .bind(to: _statuses)
            .disposed(by: self.disposeBag)

        _postRequested
            .flatMap { [weak self] nekosanTextBody -> Observable<String?> in
                guard let self = self else { return Observable<String?>.empty() }
                let decoratedBody = LocalSettingsRepository.HashTagTypes.allCases
                    .filter{LocalSettingsRepository.shared.getHashTagSetting(type: $0).isEnabled}
                    .map { $0.getTweetText() }
                    .reduce(nekosanTextBody) { [$0, $1].joined(separator: " ") }
                return self.postTweets(nekosanText: decoratedBody)
                    .map { postedText in
                        //届かなかった猫語にねこさんポイントを払わないのは、投稿していない
                        //回数ぶん階級が上がると、階級が投稿の記録として読めなくなるため
                        if let postedText = postedText {
                            self.authRepository.updateNyanNyanAccount(postedText: postedText)
                        }
                        self._isPosting.accept(false)
                        //失敗をnilで伝えるのは、加算していないポイント額を「獲得した」と
                        //告げるトーストが出て、画面とFirestoreの値が食い違うため
                        return postedText == nil ? nil : nekosanTextBody
                }
            }
            .bind(to: _postedStatus)
            .disposed(by: self.disposeBag)
    }

    //先頭へ戻すかを引数で受け取るのは、取り直す中身がどちらも同じで、
    //違うのが取り終えたあとの見せ方だけのため
    func refreshTimeline(requestedBy requester: NyanNyanTimelinePolicy.Requester,
                         scrollingToTop: Bool,
                         notifying notifyFinished: @escaping (() -> Void)) {
        self._refreshRequested.accept((requester, scrollingToTop, notifyFinished))
    }

    func toggleNekogo(at indexPath: IndexPath) {
        var statuses = self._statuses.value
        statuses?[indexPath.row].isNekogo.toggle()
        self._statuses.accept(statuses)
    }

    func post(nekogo: String) {
        self._isPosting.accept(true)
        self._postRequested.accept(nekogo)
    }

    //自分のIDが要るのは、v2のホームタイムラインが「誰の」タイムラインかを
    //URLで名指しするため。手元に無いのは未ログインのときなので、
    //Xへ問い合わせず、にゃんにゃ先生に出てきてもらう。
    //決まりごとを先に読むのは、取りに行くかどうかの判断より後に読むと、
    //止めるはずの1回目が既に飛んだ後になるため
    private func getHomeTimeLine(requestedBy requester: NyanNyanTimelinePolicy.Requester) -> Observable<[NyanNyan]?> {
        guard let userId = self.userDefaultsConnector.getString(withKey: "user_id") else {
            return Observable<[NyanNyan]?>.just(DefaultNekosan().nyanNyanStatuses)
        }
        //取得中かを決まりごとを読む前に見るのは、読んでも使い道が無く、
        //連打のぶんだけ空振りの問い合わせが増えるため
        guard !self._isFetching.value else { return Observable<[NyanNyan]?>.just(nil) }
        //Xへ要求を出すときではなくここで立てるのは、決まりごとの応答を待つ間に
        //届いた2度目が通り抜け、2回ぶんの支払いになるため
        self._isFetching.accept(true)

        return self.readTimelinePolicy()
            .flatMap { [weak self] policy -> Observable<[NyanNyan]?> in
                //取りに行かないときにnilを流すのは、手元の一覧をそのまま残すため。
                //空の配列を流すと、ねこさんが1匹も居ない画面になる
                guard let self = self,
                    policy.allowsFetch(requestedBy: requester,
                                       lastFetchedAt: self.readLastFetchedAt(),
                                       asOf: Date(),
                                       hasFetchedSinceLaunch: self._hasFetchedSinceLaunch.value),
                    let urlRequest = V2ApiRequestFactory.shared
                        .createHomeTimelineRequest(userId: userId,
                                                   maxResults: policy.tweetCount) else {
                                                    return Observable<[NyanNyan]?>.just(nil)
                }

                //読めたかではなく要求を出したことで立てるのは、読めない応答が
                //続く利用者が、間隔を素通りして何度でも取りに行けてしまうため
                self._hasFetchedSinceLaunch.accept(true)

                return self.xAuthClient
                    .executeAuthorizedRequest(urlRequest: urlRequest)
                    //取れたときだけ時刻を残すのは、読めなかった回で間隔を始めると、
                    //一覧が古いまま次の取得まで待たされるため
                    .do(onNext: { [weak self] result in
                        guard case .success = result else { return }
                        self?.saveLastFetchedAt(Date())
                    })
                    .map { $0.toNyanNyan() }
            }
            //取りに行かなかったときもここを通る。分岐ごとに下ろすと、
            //1か所でも漏れた時点で、起動し直すまで取得が止まるため
            .do(onNext: { [weak self] _ in self?._isFetching.accept(false) })
    }

    private func readTimelinePolicy() -> Observable<NyanNyanTimelinePolicy> {
        return self.firebaseClient
            .readDatabase(dbName: "config",
                          key: "timeline_policy",
                          completionHandler: { _, _ in })
            //1件で打ち切るのは、読み出しの購読が自分では畳まれず、
            //シングルトンのDisposeBagへ起動中ずっと積み上がるため
            .take(1)
            //時間切れで既定値へ進むのは、方針が返らないと取得の判断にも
            //入れず、終わりを知らせられないままインジケータが回り続けるため
            .timeout(self.policyReadTimeout, scheduler: MainScheduler.instance)
            .catchAndReturn(nil)
            .map { NyanNyanTimelinePolicy(firestoreConfigRecord: $0) }
    }

    private func readLastFetchedAt() -> Date? {
        return self.userDefaultsConnector.getString(withKey: "timeline_fetched_at")
            .flatMap { TimeInterval($0) }
            .map { Date(timeIntervalSince1970: $0) }
    }

    //端末へ残すのは、起動を跨いで引き継がれないと、開き直しただけで
    //間隔の起点が消えるため
    private func saveLastFetchedAt(_ fetchedAt: Date) {
        self.userDefaultsConnector.registerString(key: "timeline_fetched_at",
                                                  value: String(fetchedAt.timeIntervalSince1970))
    }

    //投稿できたかをHTTPの成否だけで決め、採点する本文を別に決めているのは、
    //応答を読めなかったときに、投稿が成立した事実まで巻き添えで失わないため
    private func postTweets(nekosanText: String) -> Observable<String?> {
        guard let urlRequest = V2ApiRequestFactory.shared.createPostTweetRequest(tweetBody: nekosanText) else {
            return Observable<String?>.just(nil)
        }
        return self.xAuthClient
            .executeAuthorizedRequest(urlRequest: urlRequest)
            .map { $0.toPostedText(fallingBackTo: nekosanText) }
    }
}

//変換の主語を応答と一覧の側に置いているのは、リポジトリのメソッドにすると
//リポジトリそのものを猫語へ変換しているように読めるため。
//読めなかったときにnilを返すのは、空の一覧と区別するため。空を返すと
//「ねこさんが1匹も居ない」として手元の一覧が消える
private extension Result where Success == Data, Failure == ApiError {
    func toNyanNyan() -> [NyanNyan]? {
        guard case .success(let data) = self else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode(V2TimelineResponse.self, from: data))?.toNyanNyan()
    }
}

private extension V2TimelineResponse {
    //投稿者を辞書へ組み替えてから引くのは、v2がツイートと投稿者を別の場所へ
    //返し、突き合わせの手がかりがauthorIdしか無いため
    func toNyanNyan() -> [NyanNyan] {
        //同じidが二度現れても先に来た方を採るのは、重複で組み立てを止める
        //イニシャライザだと、応答の形が想定とずれた瞬間に落ちるため
        let authors = Dictionary((self.includes?.users ?? []).map { ($0.id, $0) },
                                 uniquingKeysWith: { firstAuthor, _ in firstAuthor })
        //投稿ごとに作らないのは、内側に抱えているRelativeDateTimeFormatterが
        //生成の重い型で、使い回す前提で持たせているため
        let postedAtFormatter = PostedAtFormatter()

        //投稿者を引き当てられないツイートを落としているのは、名前の欄を
        //埋める相手が居ないため。既定値で埋めるとにゃんにゃ先生の投稿として
        //並び、先生が言っていないことを言ったことになる
        return (self.data ?? []).compactMap { post in
            guard let author = post.authorId.flatMap({ authors[$0] }) else { return nil }
            return NyanNyan(id: post.id,
                            profileUrl: author.getFineImageUrl(),
                            userName: author.name,
                            userId: author.username,
                            nyanedAt: postedAtFormatter
                                .getNyanNyanTimeStamp(apiTimeStamp: post.createdAt ?? ""),
                            nekogo: Nekosan().createNekogo(sourceStr: post.text),
                            ningengo: post.text,
                            isNekogo: true)
        }
    }
}

//この変換の主語は応答であって呼び出し元ではないため、Resultを受け手にしている。
//privateにしているのは、投稿の応答の読み方をこのファイルの外へ広げないため
private extension Result where Success == Data, Failure == ApiError {
    //読めなかったときに諦めず送った本文へ落ちるのは、投稿の成否をHTTPが既に
    //決めており、本文を読めないことを失敗として扱うと、Xに猫語が残ったまま
    //ポイントだけ消えるため。v2は値を持たない属性を応答へ書かない規約のため、
    //応答の形は将来も動きうる。属性ごとにオプショナルを増やさないのは、
    //どれが欠けてもデコードは同じように失敗し、ここ1か所で受け止めきれるため
    func toPostedText(fallingBackTo sentText: String) -> String? {
        guard case .success(let data) = self else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode(V2TweetResponse.self, from: data))?.data.text ?? sentText
    }
}
