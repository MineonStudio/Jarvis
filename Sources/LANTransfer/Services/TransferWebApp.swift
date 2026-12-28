import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum TransferWebApp {
    struct Resource {
        let data: Data
        let type: String

        var headers: [String] {
            ["Content-Type: " + type, "Cache-Control: no-store", "Referrer-Policy: no-referrer", "X-Frame-Options: DENY"]
        }
    }

    static func resource(path: String, ip: String, scope: String, canRemember: Bool, isPaired: () -> Bool) -> Resource? {
        guard path == "/" else { return assets[path] }
        let safeIP = ip.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let html = isPaired() ? WebPage.html.replacingOccurrences(of: "{{DEVICE_IP}}", with: safeIP)
            .replacingOccurrences(of: "{{ACCENT_PAIR}}", with: TransferAccent.value)
            .replacingOccurrences(of: "{{HISTORY_SCOPE}}", with: scope) : pairingPage.replacingOccurrences(of: "{{REMEMBER}}", with: canRemember ? remember : "")
        return Resource(data: Data(html.utf8), type: "text/html; charset=utf-8")
    }

    static let assets: [String: Resource] = {
        var result = [
            "/manifest.webmanifest": Resource(data: Data(manifest.utf8), type: "application/manifest+json"),
            "/sw.js": Resource(data: Data(worker.utf8), type: "text/javascript; charset=utf-8")
        ]
        for size in [180, 192, 512] {
            if let data = icon(size: size) {
                result["/icon-\(size).png"] = Resource(data: data, type: "image/png")
            }
        }
        return result
    }()

    private static let manifest = #"""
    {
      "id": "/", "start_url": "/", "scope": "/", "lang": "zh-CN",
      "name": "Jarvis 文件传输", "short_name": "文件传输", "display": "standalone",
      "theme_color": "#2469dc", "background_color": "#f4f7fc",
      "icons": [
        {"src":"/icon-192.png","sizes":"192x192","type":"image/png"},
        {"src":"/icon-512.png","sizes":"512x512","type":"image/png"},
        {"src":"/icon-512.png","sizes":"512x512","type":"image/png","purpose":"maskable"}
      ]
    }
    """#

    /// Never cache authenticated documents, API requests or transferred data.
    private static let worker = #"""
    self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
    self.addEventListener('fetch', event => {
      const req = event.request;
      if (req.method !== 'GET' || req.mode !== 'navigate' || new URL(req.url).pathname !== '/') return;
      event.respondWith(fetch(req).catch(() => new Response(`
        <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>文件传输</title><style>body{font:16px/1.65 system-ui;text-align:center;margin:24vh auto;padding:24px;color-scheme:light dark}
        a{display:inline-block;background:#2469dc;padding:10px 24px;color:white;border-radius:14px;text-decoration:none}</style>
        <h2>暂时无法连接 Mac</h2><p>请确认 Mac 已开启共享，且两台设备连接同一局域网。</p><a href="/">重新连接</a></html>`,
        {headers:{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store'}})));
    });
    """#

    static let head = #"""
    <link rel="manifest" href="/manifest.webmanifest">
    <link rel="icon" type="image/png" href="/icon-192.png">
    <link rel="apple-touch-icon" href="/icon-180.png">
    <meta name="theme-color" content="#2469dc">
    <meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-title" content="文件传输">
    <style>
      .save-app{margin:20px auto;display:block;background:none;border:0;font:600 14px system-ui;color:light-dark(#175cca,#8ebeff);padding:12px;cursor:pointer}
      #installHelp{max-width:min(352px,85vw);box-sizing:border-box;background:Canvas;color:CanvasText;border:0;border-radius:22px;padding:24px;text-align:left}
      #installHelp::backdrop{background:#10162970}#installHelp p{line-height:1.65;font-size:15px}
      #installHelp button{float:right;background:#2469dc;color:white;border:none;font:600 15px system-ui;border-radius:12px;padding:10px 20px}
      @media(display-mode:standalone){.save-app{display:none}}
    </style>
    <script>
      if(location.search || location.hash) history.replaceState(null,'','/');
      if(window.isSecureContext && 'serviceWorker' in navigator) navigator.serviceWorker.register('/sw.js').catch(()=>{});
      let installEvent;
      addEventListener('beforeinstallprompt',event=>{event.preventDefault();installEvent=event});
      addEventListener('appinstalled',()=>{document.getElementById('saveApp').hidden=true});
      addEventListener('DOMContentLoaded',()=>{
        const button=document.getElementById('saveApp');
        if(navigator.standalone || matchMedia('(display-mode: standalone)').matches) button.hidden=true;
        button.onclick=async()=>{
          if(installEvent){
            const event=installEvent;installEvent=null;
            try{await event.prompt();return}catch{}
          }
          const ios=/iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform==='MacIntel' && navigator.maxTouchPoints>1);
          const android=/Android/.test(navigator.userAgent);
          const guide=ios?'在 Safari 中打开本页，点“分享”，选择“添加到主屏幕”。若有“作为网页 App 打开”，请打开它。':
            android?'在 Chrome 菜单选择“添加到主屏幕”，再选择“安装”或“创建快捷方式”。':
            '在浏览器菜单中选择“安装应用”“添加到程序坞”或“创建快捷方式”，也可以将本页加入书签。';
          document.getElementById('instructions').textContent=guide;
          document.getElementById('insecure').hidden=window.isSecureContext || ios;
          document.getElementById('installHelp').showModal();
        };
      });
    </script>
    """#

    static let installButton = #"""
    <button class="save-app" id="saveApp" type="button">添加到主屏幕</button>
    """#

    static let installHelp = #"""
    <dialog id="installHelp" aria-labelledby="helpTitle">
      <strong id="helpTitle">保存文件传输入口</strong><p id="instructions"></p>
      <p id="insecure" hidden>当前是局域网 HTTP 地址，浏览器可能仅提供快捷方式。完整安装需要受信任的 HTTPS。</p>
      <form method="dialog"><button>知道了</button></form>
    </dialog>
    """#

    private static let remember = #"""
    <label class="remember"><input type="checkbox" id="remember" checked>记住此设备，90 天内自动连接</label>
    """#

    private static let pairingPage = #"""
    <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <meta name="color-scheme" content="light dark"><title>文件传输</title>
    \#(head)
    <style>
      *{box-sizing:border-box}body{font:16px/1.55 system-ui;margin:0;background:light-dark(#f4f7fc,#101116);color:CanvasText}
      main{max-width:420px;margin:auto;padding:max(9svh,env(safe-area-inset-top)) 20px 28px;text-align:center}
      .mark{border-radius:23%;box-shadow:0 9px 25px #165fdb30}h1{font-size:26px;letter-spacing:-.6px;margin:15px 0 26px}
      #pair{padding:26px 22px 20px;background:light-dark(white,#1e2028);border-radius:24px;box-shadow:0 6px 40px #0a23550a}
      label{display:block;font-weight:650;font-size:18px}#hint{margin:6px 0 20px;color:light-dark(#566278,#b7c2d8);font-size:14px}
      #code,#connect{width:100%;border-radius:14px;min-height:52px;appearance:none}
      #code{background:light-dark(#f5f7fb,#11141b);border:1px solid #8092b458;font:600 25px ui-monospace,monospace;letter-spacing:.36em;padding-left:.36em;text-align:center}
      #code:focus{outline:3px solid #4488ff50;border-color:#2469dc}
      .remember{display:flex;align-items:center;justify-content:center;gap:7px;font-size:14px;font-weight:450;margin-top:10px;min-height:34px;cursor:pointer}
      #remember{margin:0;width:17px;height:17px;accent-color:#2469dc}
      #connect{margin-top:14px;cursor:pointer;background:#2469dc;color:white;border:0;font:600 17px system-ui}
      #connect:disabled{opacity:.55}#error{margin-top:12px;font-size:14px;color:light-dark(#b22929,#ff9898)}#error:empty{display:none}
    </style></head>
    <body><main><img class="mark" src="/icon-192.png" alt="" width="72" height="72"><h1>Jarvis 文件传输</h1>
    <p id="resuming" role="status">正在连接 Mac…</p>
    <form id="pair" hidden method="post" action="/api/pair">
      <label for="code">输入连接码</label><p id="hint">在 Mac 的“文件传输”页面查看 6 位数字</p>
      <input id="code" type="text" inputmode="numeric" autocomplete="one-time-code" enterkeyhint="go" required maxlength="6" pattern="[0-9]{6}" aria-describedby="hint">
      {{REMEMBER}}
      <button id="connect" type="submit">连接 Mac</button><div id="error" role="alert"></div>
    </form>
    \#(installButton)
    \#(installHelp)
    </main><script>
      const code=document.getElementById('code'), connect=document.getElementById('connect'), message=document.getElementById('error');
      const form=document.getElementById('pair'), remember=document.getElementById('remember');
      const pairRequest=(headers,signal)=>fetch('/api/pair',{method:'POST',headers,signal,cache:'no-store',redirect:'error'});
      async function resume(){
        if(remember){
          const controller=new AbortController(), timeout=setTimeout(()=>controller.abort(),4000);
          try{
            const response=await pairRequest({'X-Jarvis-Action':'resume'},controller.signal);
            if(response.ok){location.replace('/');return}
          }catch{}finally{clearTimeout(timeout)}
        }
        document.getElementById('resuming').hidden=true;
        form.hidden=false;
      }
      resume();
      form.onsubmit=async event=>{
        event.preventDefault();connect.disabled=true;message.textContent='';
        try {
          const response=await pairRequest({'X-Jarvis-Code':code.value,'X-Jarvis-Remember':remember?.checked?'1':'0'});
          if(response.ok){code.value='';location.replace('/');return}
          if(response.status===500){message.textContent='未能保存配对，请取消勾选或稍后重试';return}
          message.textContent=response.status===429?'尝试次数过多，请 1 分钟后重试':'连接码不正确，请查看 Mac 上的连接码';
          code.select();
        }catch{message.textContent='连接失败，请确认两台设备在同一局域网且 Mac 已开启共享'}
        finally{connect.disabled=false}
      };
    </script></body></html>
    """#

    private static func icon(size: Int) -> Data? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ),
            let gradient = CGGradient(colorSpace: colorSpace, colorComponents: [0.19, 0.63, 1, 1, 0.12, 0.29, 0.82, 1], locations: nil, count: 2)
        else { return nil }
        let scale = CGFloat(size) / 100
        context.scaleBy(x: scale, y: scale)
        context.drawLinearGradient(gradient, start: CGPoint(x: 10, y: 100), end: CGPoint(x: 90, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(7)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        for _ in 0 ..< 2 {
            context.move(to: CGPoint(x: 24, y: 61))
            context.addLine(to: CGPoint(x: 76, y: 61))
            context.move(to: CGPoint(x: 64, y: 73))
            context.addLine(to: CGPoint(x: 76, y: 61))
            context.addLine(to: CGPoint(x: 64, y: 49))
            context.strokePath()
            context.translateBy(x: 100, y: 100)
            context.rotate(by: .pi)
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
