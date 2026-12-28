import AppKit
@testable import LANTransfer
import WebKit
import XCTest

@MainActor
final class WebPageTextHistoryTests: XCTestCase {
    @MainActor
    private struct Harness {
        let server: HTTPServer
        let root: URL
        let entry: URL
        let browser: WKWebView
        let navigation: Navigation

        func close() {
            browser.stopLoading()
            browser.loadHTMLString("", baseURL: nil)
            server.stop()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private final class Navigation: NSObject, WKNavigationDelegate {
        var ready: XCTestExpectation?
        private(set) var downloadURLs: [URL] = []

        func webView(_: WKWebView, didFinish _: WKNavigation!) {
            ready?.fulfill()
            ready = nil
        }

        func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            XCTFail("Page failed: \(error)"); ready?.fulfill(); ready = nil
        }

        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            XCTFail("Page failed: \(error)"); ready?.fulfill(); ready = nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url, url.path == "/api/file" else {
                decisionHandler(.allow)
                return
            }
            downloadURLs.append(url)
            decisionHandler(.cancel)
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                request.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: cookies)
                URLSession.shared.dataTask(with: request).resume()
            }
        }
    }

    private func load(_ entry: URL, in browser: WKWebView, navigation: Navigation) async throws {
        let ready = expectation(description: "Web page loaded")
        navigation.ready = ready
        browser.navigationDelegate = navigation
        browser.load(URLRequest(url: entry))
        await fulfillment(of: [ready], timeout: 10)
        let title = try await browser.evaluateJavaScript("document.title") as? String
        XCTAssertEqual(title, "文件传输")
        if try await browser.evaluateJavaScript("!!document.getElementById('pair')") as? Bool == true {
            try await waitFor("!document.getElementById('pair').hidden", in: browser)
            let connected = expectation(description: "Connected via code")
            navigation.ready = connected
            _ = try await browser.evaluateJavaScript("document.getElementById('code').value='012345';document.getElementById('connect').click();true")
            await fulfillment(of: [connected], timeout: 10)
        }
        XCTAssertEqual(browser.url, entry)
        try await waitFor("typeof rememberTextTransfer === 'function'", in: browser)
    }

    private func makeHarness() async throws -> Harness {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shared = root.appendingPathComponent("shared")
        let received = root.appendingPathComponent("received")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: received, withIntermediateDirectories: true)
        let server = HTTPServer(
            ip: "127.0.0.1",
            token: "012345",
            sharedDirectory: shared,
            receivedDirectory: received,
            maxBytes: 1024 * 1024
        )
        let codes = TransferCodeStore(root: root)
        try codes.save("012345")
        server.codeStore = codes
        let ready = expectation(description: "HTTP server ready")
        var port: UInt16 = 0
        server.onReady = { port = $0; ready.fulfill() }
        server.onFailure = { XCTFail($0); ready.fulfill() }
        server.start()
        await fulfillment(of: [ready], timeout: 10)
        let entry = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let browser = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let navigation = Navigation()
        try await load(entry, in: browser, navigation: navigation)
        return Harness(server: server, root: root, entry: entry, browser: browser, navigation: navigation)
    }

    private func waitFor(_ condition: String, in browser: WKWebView) async throws {
        for _ in 0 ..< 250 {
            if try await browser.evaluateJavaScript(condition) as? Bool == true {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for \(condition)")
        throw NSError(domain: "WebPageTextHistoryTests", code: 1)
    }

    private func receive(_ text: String, count: Int, in harness: Harness) async throws {
        let offered = await harness.server.offerDownloadText(text, to: "127.0.0.1")
        XCTAssertTrue(offered)
        try await waitFor("textRecords.length === \(count) && !acceptingText", in: harness.browser)
    }

    func testOpenPageReconnectsAfterRestartOnSamePortWithoutReenteringCode() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        let port = try XCTUnwrap(harness.entry.port.flatMap(UInt16.init(exactly:)))
        let next = HTTPServer(
            ip: "127.0.0.1", token: "012345",
            sharedDirectory: harness.server.sharedDirectory,
            receivedDirectory: harness.server.receivedDirectory, maxBytes: 1024
        )
        defer { next.stop() }
        next.codeStore = TransferCodeStore(root: harness.root)
        let jar = browser.configuration.websiteDataStore.httpCookieStore
        let oldCookies = await jar.allCookies()
        let session = try XCTUnwrap(oldCookies.first { $0.name == harness.server.endpoint.cookieName })
        next.onFailure = { XCTFail($0) }
        next.onReady = { XCTAssertEqual($0, port) }
        harness.server.stop()
        try await waitFor("document.querySelector('.connected').textContent==='正在重连'", in: browser)
        next.start(fixedPort: port)
        try await waitFor("document.querySelector('.connected')?.textContent==='已连接' && typeof rememberTextTransfer==='function'", in: browser)
        let newCookies = await jar.allCookies()
        XCTAssertTrue(newCookies.contains { $0.name == session.name && $0.value != session.value })
        XCTAssertEqual(browser.url, harness.entry)
        let sent = await next.offerDownloadText("重连成功", to: "127.0.0.1")
        XCTAssertTrue(sent)
        try await waitFor("document.querySelector('#historyList .value')?.textContent==='重连成功'", in: browser)
    }

    func testWebKitReopensWithOnlyDeviceCookie() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        let jar = browser.configuration.websiteDataStore.httpCookieStore
        let cookies = await jar.allCookies()
        let device = try XCTUnwrap(cookies.first { $0.name == harness.server.endpoint.deviceCookieName })
        XCTAssertTrue(device.isHTTPOnly)
        XCTAssertNotNil(device.expiresDate)
        let session = try XCTUnwrap(cookies.first { $0.name == harness.server.endpoint.cookieName })
        await jar.deleteCookie(session)
        browser.load(URLRequest(url: harness.entry))
        try await waitFor("typeof rememberTextTransfer === 'function' && document.readyState === 'complete'", in: browser)
        for _ in 0 ..< 100 {
            let current = await jar.allCookies()
            if current.contains(where: { $0.name == session.name && $0.value != session.value }) {
                try await waitFor("!!document.getElementById('textInput')", in: browser)
                XCTAssertEqual(browser.url, harness.entry)
                return
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTFail("Device cookie did not restore a fresh session")
    }
}

extension WebPageTextHistoryTests {
    private func selectAction(_ action: String, index: Int, in browser: WKWebView) async throws {
        _ = try await browser.evaluateJavaScript("""
        historyList.querySelectorAll('.record')[\(index)].dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true}));
        messageMenu.querySelector('[data-action="\(action)"]').click();true
        """)
    }

    func testSearchJumpsWithinConversationAndPreservesHistory() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        _ = try await browser.evaluateJavaScript("""
        rememberTextTransfer('download','first','网页 Notes','已接收');
        rememberFile({id:'second',file:{name:'Notes.PDF',size:4800}},false,'已完成',false,false);
        rememberTextTransfer('upload','third','https://example.com','已接收');
        rememberFile({id:'fourth',file:{name:'图片.jpg',size:320}},false,'连接中断',true,false);
        true
        """)
        let all = "Array.from(document.querySelectorAll('#historyList .record:not([hidden])'), item=>item.dataset.transferId)"
        let order = try await browser.evaluateJavaScript(all) as? [String]
        XCTAssertEqual(order, ["first", "second", "third", "fourth"])
        _ = try await browser.evaluateJavaScript("""
        toggleSearch.click();
        recordSearch.value='notes';recordSearch.dispatchEvent(new Event('input'));true
        """)
        try await waitFor("historyList.querySelectorAll('.record')[1].classList.contains('flash') && hits.textContent==='1/2'", in: browser)
        let matched = try await browser.evaluateJavaScript(all) as? [String]
        XCTAssertEqual(matched, order)
        _ = try await browser.evaluateJavaScript("older.click();true")
        try await waitFor("historyList.querySelector('.record').classList.contains('flash') && hits.textContent==='2/2'", in: browser)
        _ = try await browser.evaluateJavaScript("historyList.querySelector('.record').querySelector('.record-body').click();true")
        try await waitFor("!historyList.querySelector('.record').classList.contains('expanded') && !messageMenu.open", in: browser)
        try await selectAction("expand", index: 0, in: browser)
        let expanded = try await browser.evaluateJavaScript("historyList.querySelector('.record').classList.contains('expanded')") as? Bool
        XCTAssertEqual(expanded, true)
        try await load(harness.entry, in: browser, navigation: harness.navigation)
        let restored = try await browser.evaluateJavaScript(all) as? [String]
        XCTAssertEqual(restored, order)
    }

    func testChatFollowsNewMessagesUnlessReadingHistory() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        _ = try await browser.evaluateJavaScript("""
        for(let i=0;i<24;i++)rememberTextTransfer(i%2?'upload':'download',i,'消息 '+i,'已完成');
        true
        """)
        let atBottom = "stream.scrollTop>0 && stream.scrollHeight-stream.scrollTop-stream.clientHeight<2 && latest.hidden"
        try await waitFor(atBottom, in: browser)
        let preserved = try await browser.evaluateJavaScript("""
        stream.scrollTop=0;stream.dispatchEvent(new Event('scroll'));
        rememberTextTransfer('download','next','新消息','已完成');
        stream.scrollTop===0 && !latest.hidden && historyList.lastChild.dataset.transferId==='next'
        """) as? Bool
        XCTAssertEqual(preserved, true)
        _ = try await browser.evaluateJavaScript("latest.click();true")
        try await waitFor(atBottom, in: browser)
    }

    func testAccentOnlyChangesSentBubblesAndImageHasDedicatedLayout() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        let correct = try await browser.evaluateJavaScript("""
        rememberTextTransfer('download','one','收到','已完成');
        rememberTextTransfer('upload','two','发出','已完成');
        rememberFile({id:'three',file:{name:'照片.jpg',size:300}},false,'已完成',false,false);
        const colors=()=>Array.from(historyList.querySelectorAll('.record'),r=>getComputedStyle(r).backgroundColor);
        applyTheme('#AA1122,#AA1122');const before=colors();applyTheme('#33DD88,#33DD88');const after=colors();
        before[0]===after[0] && before[1]!==after[1] && before[2]===after[2] && after[2]==='rgba(0, 0, 0, 0)' &&
        historyList.lastChild.dataset.kind==='image' && !document.querySelector('[data-filter]')
        """) as? Bool
        XCTAssertEqual(correct, true)
    }

    func testDaySeparatorsAndMediaTimesRemainSearchable() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        let result = try await browser.evaluateJavaScript("""
        const year=new Date().getFullYear();
        textRecords.push({direction:'upload',id:'old',text:'text',time:new Date(year-1,11,31,23,58).getTime()});
        sentFiles.push({id:'video',name:'跨年.mp4',size:8,time:new Date(year,0,1,0,1).getTime(),cancelled:true,status:'已取消'});
        sentFiles.push({id:'photo',name:'跨年.png',size:12,time:new Date(year,0,1,7,3).getTime()});
        renderHistory();renderHistory();
        const dates=Array.from(historyList.querySelectorAll('.day'),e=>e.textContent);
        const clocks=Array.from(historyList.querySelectorAll('time'),e=>e.textContent);
        const media=Array.from(historyList.querySelectorAll('.visual-media'));
        recordSearch.value='跨年';searchHistory(false);
        dates.join(',')===(year-1)+'年12月31日,1月1日' && clocks.join(',')==='23:58,00:01,07:03' &&
        matches.length===2 && media.length===2 && media.every(r=>r.classList.contains('unavailable') &&
          getComputedStyle(r.querySelector('.value')).display==='none' && getComputedStyle(r.querySelector('.summary')).position==='absolute')
        """) as? Bool
        XCTAssertEqual(result, true)
    }

    func testStandaloneImagesAndUnavailableFiles() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        _ = try await browser.evaluateJavaScript("""
        fetch('/icon-180.png').then(res=>res.blob()).then(blob=>{
          rememberFile({id:'preview',name:'图片.png',size:blob.size,blob},true,'已完成',false,false);
          rememberFile({id:'cancel',name:'取消.png',size:blob.size,blob},true,'已取消',false,true);
          rememberFile({id:'missing',name:'失效.jpg',size:80},true,'已完成',false,false);
          rememberFile({id:'broken',name:'损坏.jpg',size:3,blob:new Blob(['bad'])},true,'已完成',false,false);
          rememberFile({id:'failed',file:new File(['abc'],'失败.zip')},false,'连接失败',true,false);
        });true
        """)
        try await waitFor("historyList.querySelectorAll('.unavailable svg').length===4 && historyList.querySelector('.record').classList.contains('ready')", in: browser)
        _ = try await browser.evaluateJavaScript("historyList.querySelectorAll('.record')[1].querySelector('.record-body').click();true")
        try await waitFor("filePreview.hidden && !historyList.querySelector('.unavailable img')", in: browser)
        _ = try await browser.evaluateJavaScript("historyList.querySelector('.record').querySelector('.record-body').click();true")
        try await waitFor("!filePreview.hidden && document.getElementById('previewImage').naturalWidth===180", in: browser)
    }

    func testLongPressIgnoresReleaseClickAndDoesNotTriggerDuringScroll() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        _ = try await browser.evaluateJavaScript("""
        rememberTextTransfer('download','one','长按','已完成');
        const touchRow=historyList.querySelector('.record');
        const press=()=>touchRow.onpointerdown({pointerType:'touch',isPrimary:true,clientX:30,clientY:100});
        press();touchRow.onpointermove({clientX:30,clientY:150});true
        """)
        try await Task.sleep(for: .milliseconds(560))
        try await waitFor("!messageMenu.open", in: browser)
        _ = try await browser.evaluateJavaScript("press();true")
        try await waitFor("messageMenu.open", in: browser)
        let preserved = try await browser.evaluateJavaScript("""
        touchRow.onpointerup();
        messageMenu.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true,detail:1}));
        messageMenu.open
        """) as? Bool
        XCTAssertEqual(preserved, true)
    }

    func testBatchUploadKeepsSeparateCompletedRows() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        _ = try await browser.evaluateJavaScript("""
        enqueueUploads([new File(['one'],'one.txt'),new File(['two'],'two.txt')]);true
        """)
        try await waitFor("sentFiles.length===2 && !activeUpload", in: browser)
        let names = try await browser.evaluateJavaScript("Array.from(historyList.querySelectorAll('strong'), item=>item.textContent)") as? [String]
        XCTAssertEqual(names, ["one.txt", "two.txt"])
        let complete = try await browser.evaluateJavaScript("sentFiles.every(item=>!item.error && !item.cancelled) && !uploadTask.classList.contains('visible')") as? Bool
        XCTAssertEqual(complete, true)
    }

    func testReceivedTextsRemainSeparateCopyableAndSurviveRefresh() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        _ = try await harness.browser.evaluateJavaScript("window.__copies=[]; copyText=async value=>{window.__copies.push(value)}; true")
        let first = "https://example.com/first"
        let second = "第二条文本 <img src=x onerror=alert(1)>"
        try await receive(first, count: 1, in: harness)
        try await receive(second, count: 2, in: harness)
        try await receive(first, count: 3, in: harness)
        let texts = try await harness.browser.evaluateJavaScript("Array.from(document.querySelectorAll('#historyList [data-kind=text] pre'), node=>node.textContent)") as? [String]
        XCTAssertEqual(texts, [first, second, first])
        let linkCount = try await harness.browser.evaluateJavaScript("document.querySelectorAll('#historyList [data-kind=text] .link').length") as? Int
        XCTAssertEqual(linkCount, 2)
        let imageCount = try await harness.browser.evaluateJavaScript("document.querySelectorAll('#historyList [data-kind=text] img').length") as? Int
        XCTAssertEqual(imageCount, 0)
        try await waitFor("!historyList.querySelector('a,button')", in: harness.browser)
        try await selectAction("copy", index: 1, in: harness.browser)
        try await waitFor("window.__copies.length === 1", in: harness.browser)
        let copied = try await harness.browser.evaluateJavaScript("window.__copies[0]") as? String
        XCTAssertEqual(copied, second)

        try await load(harness.entry, in: harness.browser, navigation: harness.navigation)
        let restored = try await harness.browser.evaluateJavaScript("Array.from(document.querySelectorAll('#historyList [data-kind=text] pre'), node=>node.textContent)") as? [String]
        XCTAssertEqual(restored, [first, second, first])
    }

    func testClipboardFailureStillRetainsTextsAndAllowsTheNextTransfer() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        _ = try await harness.browser.evaluateJavaScript("copyText=async()=>{throw Error('clipboard unavailable')}; true")
        try await receive("first", count: 1, in: harness)
        try await receive("second", count: 2, in: harness)
        let texts = try await harness.browser.evaluateJavaScript("Array.from(document.querySelectorAll('#historyList [data-kind=text] pre'), node=>node.textContent)") as? [String]
        XCTAssertEqual(texts, ["first", "second"])
    }

    func testMultipleTextsSentFromBrowserKeepIndependentRecords() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        for count in 1 ... 3 {
            _ = try await harness.browser.evaluateJavaScript("textInput.value='message-\(count)'; sendText(); true")
            try await waitFor("textRecords.length === \(count) && activeTextSend === null", in: harness.browser)
        }
        let texts = try await harness.browser.evaluateJavaScript("Array.from(document.querySelectorAll('#historyList [data-kind=text] pre'), node=>node.textContent)") as? [String]
        XCTAssertEqual(texts, ["message-1", "message-2", "message-3"])
        let activeTaskHidden = try await harness.browser.evaluateJavaScript("!uploadTask.classList.contains('visible')") as? Bool
        XCTAssertEqual(activeTaskHidden, true)
    }

    func testSingleFileArrivesEvenWhenBrowserBlocksAutomaticDownload() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let browser = harness.browser
        _ = try await browser.evaluateJavaScript("""
        window.downloadAttempts=0;
        HTMLAnchorElement.prototype.click=function(){window.downloadAttempts++};
        true
        """)
        try Data("offline".utf8).write(to: harness.server.sharedDirectory.appendingPathComponent("file.txt"))
        let sent = await harness.server.offerDownload(name: "file.txt", to: "127.0.0.1")
        XCTAssertTrue(sent)
        try await waitFor("receivedFiles.length===1 && !activeDownload && receivedFiles[0].blob?.size===7", in: browser)
        try await waitFor("historyList.querySelector('.excerpt')?.textContent==='offline'", in: browser)
        try await selectAction("save", index: 0, in: browser)
        try await waitFor("window.downloadAttempts===2", in: browser)
    }

    func testDirectReceptionKeepsEveryReceivedFileOpenable() async throws {
        let harness = try await makeHarness()
        defer { harness.close() }
        let shared = harness.root.appendingPathComponent("shared")
        try Data("hello".utf8).write(to: shared.appendingPathComponent("notes.txt"))
        try Data("bin".utf8).write(to: shared.appendingPathComponent("payload.bin"))
        let batch = UUID()
        _ = try await harness.browser.evaluateJavaScript("window.__downloads=[]; window.__opens=[]; const nativeClick=HTMLAnchorElement.prototype.click; HTMLAnchorElement.prototype.click=function(){if(this.download){window.__downloads.push(String(this.href)); fetch(this.href,{cache:'no-store'}); return} return nativeClick.call(this)}; openStoredFile=record=>{window.__opens.push(record.name)}; true")
        let first = await harness.server.offerDownload(
            name: "notes.txt", to: "127.0.0.1", batch: DownloadBatch(id: batch, index: 1, count: 2)
        )
        XCTAssertNotNil(first)
        try await waitFor("receivedFiles.length === 1", in: harness.browser)
        let second = await harness.server.offerDownload(
            name: "payload.bin", to: "127.0.0.1", batch: DownloadBatch(id: batch, index: 2, count: 2)
        )
        XCTAssertNotNil(second)
        _ = try await harness.browser.evaluateJavaScript("checkOffer(); true")
        try await waitFor("receivedFiles.length === 2 && activeDownload === null", in: harness.browser)
        let names = try await harness.browser.evaluateJavaScript("Array.from(document.querySelectorAll('#historyList [data-kind=file][data-direction=download] strong'), node=>node.textContent)") as? [String]
        XCTAssertEqual(names, ["notes.txt", "payload.bin"])
        let downloads = try await harness.browser.evaluateJavaScript("window.__downloads.slice()") as? [String]
        XCTAssertEqual(downloads?.count, 2)
        XCTAssertEqual(downloads?.allSatisfy { !$0.contains("inline=1") && !$0.contains("&t=") }, true)
        try await waitFor("Array.from(document.querySelectorAll('#historyList [data-kind=file][data-direction=download] pre'), node=>node.textContent).includes('hello')", in: harness.browser)
        try await selectAction("preview", index: 1, in: harness.browser)
        try await waitFor("filePreview.hidden === false", in: harness.browser)
        let openedBefore = try await harness.browser.evaluateJavaScript("window.__opens.slice()") as? [String]
        XCTAssertEqual(openedBefore, [])
        _ = try await harness.browser.evaluateJavaScript("closePreview();true")
        try await selectAction("open", index: 1, in: harness.browser)
        let opened = try await harness.browser.evaluateJavaScript("window.__opens.slice()") as? [String]
        XCTAssertEqual(opened, ["payload.bin"])
        let downloadsAfterOpen = try await harness.browser.evaluateJavaScript("window.__downloads.slice()") as? [String]
        XCTAssertEqual(downloadsAfterOpen?.count, 2)
        _ = try await harness.browser.evaluateJavaScript("historyList.querySelector('.record').querySelector('.record-body').click();true")
        try await waitFor("filePreview.hidden === false && previewFrame.hidden === false", in: harness.browser)
        let previewName = try await harness.browser.evaluateJavaScript("document.getElementById('previewName').textContent") as? String
        XCTAssertEqual(previewName, "notes.txt")
        try FileManager.default.removeItem(at: shared.appendingPathComponent("notes.txt"))
        _ = try await harness.browser.evaluateJavaScript("closePreview();historyList.querySelector('.record').querySelector('.record-body').click();true")
        try await waitFor("filePreview.hidden && historyList.querySelector('.record').classList.contains('unavailable')", in: harness.browser)
    }
}
