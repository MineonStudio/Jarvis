/// Layout and interactions for the browser's local, per-share history.
enum TransferWebList {
    static let style = #"""
    :root{
      font:16px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;color-scheme:light dark;
      --ink:#1c2027;--muted:#767c86;--bg:#f5f6f8;--card:#fff;--line:#e4e7eb;--surface:#edeff3;
      --accent:#1865bb;--green:#24895b;--red:#c33844;--theme:var(--light,#0091ff);--out:color-mix(in srgb,var(--theme) 18%,white);
      --shadow:0 1px 4px #1b26380a,0 0 0 0.5px #1b263806
    }
    @media(prefers-color-scheme:dark){
      :root{--ink:#eff2f7;--muted:#a6adb9;--bg:#171a20;--card:#292d35;--surface:#353a46;--line:#383c44;
        --accent:#a4ceff;--green:#53d7ac;--red:#ff929b;--theme:var(--dark,#0091ff);--out:color-mix(in srgb,var(--theme) 35%,var(--card))}
    }
    *{box-sizing:border-box}[hidden]{display:none!important}
    body{margin:0;background:var(--bg);color:var(--ink);overflow:hidden}button,input{font:inherit;color:inherit}
    button,a,label[for]{cursor:pointer;-webkit-tap-highlight-color:transparent}button{border:0;padding:0;background:none}
    button:disabled{opacity:.38;cursor:default}:focus-visible{outline:2px solid var(--accent);outline-offset:1px}
    svg{display:block;flex:none;width:20px;height:20px;fill:none;stroke:currentColor;stroke-width:1.75;stroke-linecap:round;stroke-linejoin:round}
    main{max-width:840px;margin:auto;height:100vh;height:100dvh;display:flex;flex-direction:column;
      padding:max(12px,env(safe-area-inset-top)) 0 max(12px,env(safe-area-inset-bottom))}
    .top,.composer,.text-composer,.metadata,.record,.record-body,.find,.task-head,.task-foot{display:flex;align-items:center}
    .top{padding:4px 10px 12px 19px}h1,h2{font-size:19px;font-weight:650;line-height:1.28;margin:0;letter-spacing:-.4px}
    .identity{margin-right:auto}.connection{font-size:11px;color:var(--muted);margin-top:4px}
    .connected:before{content:"";display:inline-block;width:6px;height:6px;border-radius:50%;background:var(--green);margin-right:5px;vertical-align:1px}
    .icon-btn,.pick{display:grid;place-items:center;height:44px;width:42px;flex:none;border-radius:13px}
    .find{gap:3px;min-width:0;width:100%}.top:has(.find:not([hidden]))>:not(.find){display:none}
    #recordSearch{height:40px;flex:1;min-width:0;background:var(--card);border:1px solid var(--line);border-radius:13px;padding:0 12px}
    #hits{margin-inline:5px;font-size:12px;color:var(--muted);white-space:nowrap;font-variant-numeric:tabular-nums}
    .find .icon-btn{width:38px}
    .record,.task{user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;cursor:context-menu;touch-action:pan-y pinch-zoom}
    .record.flash,.task.flash{outline:2px solid var(--theme);animation:pulse .72s ease-in-out;outline-offset:1px}
    @keyframes pulse{0%,100%{transform:scale(1)}30%,60%{transform:scale(1.04)}}
    #messageMenu{position:fixed;inset:auto;margin:0;padding:5px;min-width:162px;max-width:min(300px,90vw);border:1px solid var(--line);
      background:var(--card);color:var(--ink);border-radius:16px;box-shadow:0 8px 42px #0002}
    #messageMenu::backdrop{background:#14192018}#messageMenu button{display:block;text-align:left;padding:8px 14px;width:100%;min-height:42px;border-radius:11px;font-size:15px}
    #messageMenu button:hover{background:var(--surface)}
    #messageFeedback{position:absolute;left:50%;bottom:100%;transform:translateX(-50%);padding:7px 14px;border-radius:20px;background:var(--ink);color:var(--bg);font-size:13px}
    #options{background:var(--card);color:var(--ink);width:min(330px,90vw);padding:22px;border:0;border-radius:22px;text-align:center}
    #options::backdrop{background:#1216206b}#options button{font:500 15px system-ui;display:block;width:100%;padding:14px 0;margin:4px 0}
    #options .save-app[hidden]{display:none}#forget{color:var(--red)}
    .transfers{flex:1;min-height:0;overflow:auto;overscroll-behavior:contain;scrollbar-width:thin;padding:0 clamp(12px,4vw,24px)}
    .timeline{display:flex;min-height:100%;flex-direction:column;padding:4px 2px 8px}
    #historyList{display:flex;flex-direction:column;gap:12px}
    .day{font-size:12px;font-weight:500;align-self:center;padding:3px 10px;border-radius:20px;color:color-mix(in srgb,var(--ink) 78%,transparent);background:color-mix(in srgb,var(--ink) 6%,transparent)}
    .record,.task{width:fit-content;max-width:min(91%,550px);padding:11px 14px;background:var(--card);box-shadow:var(--shadow);border-radius:18px 18px 18px 5px}
    .record[data-direction=upload],#uploadTask{align-self:flex-end;background:var(--out);border-radius:18px 18px 5px 18px;--muted:color-mix(in srgb,var(--ink) 68%,var(--out))}
    .record-body{gap:11px;min-width:0;text-align:left;flex:1}
    .record.attachment,.record.attachment[data-direction=upload]{padding:0;background:none;box-shadow:none;border-radius:11px;--muted:inherit}
    .attachment .record-body{flex-direction:column;align-items:flex-start;gap:6px}
    .attachment[data-direction=upload] .record-body{align-items:flex-end}
    .attachment .glyph{position:relative;width:auto;height:auto;max-width:min(245px,68vw);min-width:60px;min-height:44px;background:none;color:var(--ink);font-weight:500}
    .attachment .glyph img{width:auto;height:auto;max-width:100%;max-height:190px;object-fit:contain;pointer-events:none}
    .attachment .glyph .excerpt{width:min(245px,68vw);margin:0;padding:12px;background:var(--card);text-align:left;font:13px/1.5 ui-monospace,monospace;
      display:-webkit-box;-webkit-line-clamp:6;-webkit-box-orient:vertical;white-space:pre-wrap;overflow-wrap:anywhere}
    .attachment .summary{display:flex;gap:6px;align-items:baseline;max-width:min(245px,70vw);flex:auto}
    .attachment .summary strong{font-size:12px;font-weight:500;color:var(--muted);-webkit-line-clamp:1;min-width:0}
    .attachment .metadata{margin:0;flex:none;font-size:11px;max-width:65%}
    .attachment .metadata small{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
    .attachment.ready .record-body{cursor:zoom-in}
    .attachment.unavailable .glyph{width:min(174px,65vw);height:110px;background:color-mix(in srgb,var(--ink) 6%,transparent);color:var(--muted)}
    .attachment .glyph svg{width:32px;height:32px;stroke-width:1.4}
    .attachment .play{position:absolute;inset:50% auto auto 50%;transform:translate(-50%,-50%);background:#0008;color:#fff;border-radius:50%;font-size:18px;line-height:42px;width:42px;text-align:center}
    .attachment .audio{display:flex;align-items:center;gap:10px;font-size:15px;padding:8px 0}
    .glyph{display:grid;place-items:center;flex:none;width:43px;height:43px;border-radius:11px;overflow:hidden;background:linear-gradient(145deg,#68acff,#2269da);color:white;font-size:11px;font-weight:750}
    .glyph img{width:100%;height:100%;min-height:0;object-fit:cover}.record:not(.attachment) .glyph.document{background:linear-gradient(145deg,#ff795d,#e3383b)}
    [data-kind=file]:not(.attachment) .glyph.media{background:linear-gradient(145deg,#513568,#db8484 80%,#eec492)}
    .summary{flex:1;min-width:0}.summary strong,.summary pre{display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;margin:0;overflow:hidden;white-space:pre-wrap;overflow-wrap:anywhere;font:580 15px/1.43 system-ui}
    .summary pre{font-weight:400;-webkit-line-clamp:6}.summary .link{color:var(--accent)}
    .expanded .summary strong,.expanded .summary pre{display:block}
    .metadata{font-size:11.5px;line-height:1.35;color:var(--muted);gap:5px;flex-wrap:wrap;margin-top:4px;overflow-wrap:anywhere}
    .metadata time{font-variant-numeric:tabular-nums;margin-left:auto;white-space:nowrap}.metadata small{font-size:inherit}
    [data-kind=text] .metadata{justify-content:flex-end}.record[data-kind=text]{padding-block:9px}
    [data-kind=text] .summary{display:flex;flex-wrap:wrap;align-items:flex-end;column-gap:9px}
    [data-kind=text] .metadata{margin-left:auto}
    .visual-media .record-body{position:relative}
    .visual-media .summary{position:absolute;right:6px;bottom:6px;max-width:calc(100% - 12px);pointer-events:none}
    .visual-media .summary strong,.visual-media .metadata span{display:none}
    .visual-media .metadata{max-width:100%;flex-wrap:nowrap;color:white;line-height:1.3;font-weight:500}
    .visual-media.unavailable .glyph{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:5px;font-size:12px}
    .visual-media.unavailable .glyph small{max-width:95%;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:inherit}
    .visual-media time{padding:2px 6px;background:#0009;border-radius:12px}
    .composer{gap:3px;padding:10px 16px 0 7px;position:relative}.text-composer{flex:1;gap:6px;min-width:0;background:var(--card);border-radius:23px;padding:6px 6px 6px 16px;box-shadow:var(--shadow)}
    .text-composer input{min-width:0;flex:1;background:none;border:0;outline:none;padding:0;font-size:16px}
    .text-composer input::placeholder{font-size:15px;color:var(--muted)}
    .send-text{display:grid;place-items:center;background:#1978ef;color:white;border-radius:50%;width:34px;height:34px}.pick svg{width:25px;height:25px}
    .pick.disabled{opacity:.4;pointer-events:none}input[type=file]{display:none}
    #latest{position:absolute;right:18px;bottom:calc(100% + 6px);display:flex;align-items:center;gap:5px;font-size:13px;padding:9px 13px;border-radius:30px;background:var(--card);box-shadow:0 2px 14px #141a291f}
    #latest svg{width:15px;height:15px}.empty{margin:auto 0;text-align:center;color:var(--muted);font-size:13px;padding:14px}
    .empty svg{width:34px;height:34px;margin:0 auto 14px;stroke-width:1.3}.empty strong{font-weight:550;display:block;color:var(--ink);font-size:16px;margin-bottom:6px}
    .timeline:has(.task.visible) .empty{display:none}.task{display:none;padding:14px;margin-top:12px;width:320px}.task.visible{display:block}
    .task-head,.task-foot{justify-content:space-between;gap:10px;font-size:14px}
    .task-head strong{overflow-wrap:anywhere}.task-head span{color:var(--accent);font-weight:650}
    .task-foot{color:var(--muted);font-size:13px}.rail{height:4px;border-radius:9px;overflow:hidden;background:#8892a02b;margin:10px 0}
    .fill{background:#2788fc;height:100%;width:0;transition:width .2s}
    .text-content pre{margin:8px 0;max-height:96px;overflow:auto;white-space:pre-wrap;overflow-wrap:anywhere;font:14px/1.45 system-ui}
    .button{border-radius:11px;min-height:40px;padding:8px 14px;font:600 14px system-ui;color:white;background:#2469dc}
    .button.secondary{color:var(--ink);background:var(--surface)}.task-actions{display:flex;flex:none;gap:8px}
    .notice{font-size:13px;margin:8px 5px 0;overflow-wrap:anywhere}.notice:empty{display:none}.error{color:var(--red)}.good{color:var(--green)}
    """#

    static let toolbar = #"""
    <header class="top">
      <div class="identity">
        <h1>文件传输助手</h1>
        <div class="connection"><span class="connected">已连接</span> · {{DEVICE_IP}}</div>
      </div>
      <button class="icon-btn" id="showOptions" aria-label="连接选项">
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="3.5"/></svg>
      </button>
      <button class="icon-btn" id="toggleSearch" aria-label="搜索传输记录" aria-controls="recordSearch">
        <svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.8"/><path d="m16 16 5 5"/></svg>
      </button>
      <div class="find" hidden>
        <input type="search" id="recordSearch" placeholder="搜索文件或文本" aria-label="搜索文件名、文本或链接" enterkeyhint="search">
        <span id="hits" role="status"></span>
        <button class="icon-btn" id="older" aria-label="上一条匹配消息"><svg viewBox="0 0 24 24"><path d="m5 15 7-7 7 7"/></svg></button>
        <button class="icon-btn" id="newer" aria-label="下一条匹配消息"><svg viewBox="0 0 24 24"><path d="m5 9 7 7 7-7"/></svg></button>
        <button class="icon-btn" id="closeSearch" aria-label="关闭搜索"><svg viewBox="0 0 24 24"><path d="m6 6 12 12M18 6 6 18"/></svg></button>
      </div>
    </header>
    """#

    static let records = #"""
    <div id="historyList" role="log" aria-label="传输记录"></div>
    <div class="empty" id="emptyRecords">
      <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M2 14 6 5h12l4 9v5a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1zM2 14h6l2 3h4l2-3h6"/></svg>
      <strong>暂无消息</strong><span>点击下方加号发送文件，或直接输入文本</span>
    </div>
    """#
}

extension TransferWebList {
    static let script = #"""
    const historyList=document.getElementById('historyList'), emptyRecords=document.getElementById('emptyRecords');
    const recordSearch=document.getElementById('recordSearch'), toggleSearch=document.getElementById('toggleSearch');
    const options=document.getElementById('options');
    let appliedTheme;
    function applyTheme(pair){
      if(!pair||appliedTheme===pair||!/^#[a-f0-9]{6},#[a-f0-9]{6}$/i.test(pair))return;
      const [light,dark]=pair.split(',');
      document.documentElement.style.setProperty('--light',light);
      document.documentElement.style.setProperty('--dark',dark);
      appliedTheme=pair;
    }
    applyTheme('{{ACCENT_PAIR}}');
    document.getElementById('showOptions').onclick=()=>options.showModal();
    document.getElementById('saveApp').addEventListener('click',()=>options.close());
    const stream=document.querySelector('.transfers'),latest=document.getElementById('latest');
    let following=true,lastScrollTop=0;
    function jumpToLatest(){stream.scrollTop=stream.scrollHeight;lastScrollTop=stream.scrollTop;following=true;latest.hidden=true}
    latest.onclick=jumpToLatest;
    stream.addEventListener('scroll',()=>{
      // A delayed thumbnail can grow the timeline before the previous scroll event arrives.
      const bottom=stream.scrollHeight-stream.scrollTop-stream.clientHeight<46;
      following=bottom || (following && stream.scrollTop>=lastScrollTop);
      lastScrollTop=stream.scrollTop;
      latest.hidden=following;
    },{passive:true});
    const observer=new ResizeObserver(()=>{if(following)jumpToLatest()});
    observer.observe(stream);observer.observe(document.querySelector('.timeline'));
    if(window.visualViewport){
      const frame=document.querySelector('main');
      function fitKeyboard(){
        if(visualViewport.scale!==1)return;
        frame.style.height=visualViewport.height+'px';
        frame.style.transform='translateY('+visualViewport.offsetTop+'px)';
      }
      visualViewport.addEventListener('resize',fitKeyboard);
      visualViewport.addEventListener('scroll',fitKeyboard);
      fitKeyboard();
    }
    const sentKey='jarvis.file-transfer.files-sent:'+location.host+':{{HISTORY_SCOPE}}';
    let sentFiles=[];
    try{
      const saved=JSON.parse(sessionStorage.getItem(sentKey)||'[]');
      if(Array.isArray(saved))sentFiles=saved.filter(item=>item && typeof item.id==='string' && typeof item.name==='string');
    }catch{}

    function node(tag,classes,text){
      const element=document.createElement(tag);
      if(classes)element.className=classes;
      if(text!==undefined)element.textContent=text;
      return element;
    }
    const findBar=recordSearch.parentElement,hits=document.getElementById('hits');
    const older=document.getElementById('older'),newer=document.getElementById('newer');
    let matches=[],currentMatch=null,searchTimer,flashTimer;
    function clearFlash(){
      clearTimeout(flashTimer);
      currentMatch?.classList.remove('flash');
    }
    function navigate(step=0){
      if(!matches.length)return;
      clearFlash();
      const index=(Math.max(0,matches.indexOf(currentMatch))+step+matches.length)%matches.length;
      currentMatch=matches[index];
      hits.textContent=(index+1)+'/'+matches.length;
      following=false;
      currentMatch.scrollIntoView({block:'center',behavior:'instant'});
      const target=currentMatch;
      void target.offsetWidth;
      target.classList.add('flash');
      flashTimer=setTimeout(()=>target.classList.remove('flash'),740);
      latest.hidden=following=stream.scrollHeight-stream.scrollTop-stream.clientHeight<46;
    }
    function searchHistory(jump){
      const term=recordSearch.value.trim().toLocaleLowerCase();
      matches=term?[...historyList.querySelectorAll('.record')].reverse().filter(row=>row.querySelector('.value').textContent.toLocaleLowerCase().includes(term)):[];
      if(jump||!matches.includes(currentMatch)){clearFlash();currentMatch=matches[0]}
      older.disabled=newer.disabled=!matches.length;
      hits.textContent=!term?'':matches.length?(matches.indexOf(currentMatch)+1)+'/'+matches.length:'无结果';
      if(jump)navigate();
    }
    toggleSearch.onclick=()=>{findBar.hidden=false;searchHistory(false);recordSearch.focus()};
    function closeSearch(){
      clearTimeout(searchTimer);searchTimer=null;recordSearch.value='';searchHistory(true);
      findBar.hidden=true;toggleSearch.focus({preventScroll:true});
    }
    document.getElementById('closeSearch').onclick=closeSearch;
    recordSearch.oninput=event=>{
      clearTimeout(searchTimer);
      if(!event.isComposing)searchTimer=setTimeout(()=>{searchTimer=null;searchHistory(true)},140);
      else searchTimer=null;
    };
    recordSearch.oncompositionend=()=>recordSearch.oninput({isComposing:false});
    recordSearch.onkeydown=event=>{
      if(event.isComposing)return;
      if(event.key==='Escape')closeSearch();
      if(event.key==='Enter'){
        event.preventDefault();
        if(searchTimer){clearTimeout(searchTimer);searchTimer=null;searchHistory(true)}else navigate(event.shiftKey?-1:1);
      }
    };
    older.onclick=()=>navigate(1);newer.onclick=()=>navigate(-1);
    \#(messageMenus)
    function markVisualMedia(row,type){
      if(type.startsWith('image/'))row.dataset.kind='image';
      if(type.startsWith('image/')||type.startsWith('video/'))row.classList.add('visual-media');
    }
    function renderRecord(record,kind,direction){
      const text=kind==='text', url=text && linkURL(record.text), received=direction==='download';
      const row=node('article','record'), body=node('div','record-body'), glyph=node('span','glyph');
      row.dataset.transferId=record.id;row.dataset.direction=direction;row.dataset.kind=kind;
      row.setAttribute('aria-label',received?'收到的消息':'发出的消息');
      glyph.setAttribute('aria-hidden','true');
      if(!text){
        const ext=record.name.match(/\.([a-z0-9]{1,4})$/i)?.[1]?.toUpperCase();
        glyph.textContent=ext||'FILE';
        markVisualMedia(row,mimeOf(record.name));
        row.setAttribute('aria-label',row.getAttribute('aria-label')+' '+record.name);
        if(ext==='PDF')glyph.classList.add('document');
        if(/^(MOV|MP4|MP3|M4A|JPG|PNG|WEBP|HEIC)$/.test(ext))glyph.classList.add('media');
      }
      const summary=node('div','summary'), value=node(text?'pre':'strong','value',text?record.text:record.name);
      const meta=node('div','metadata');
      const problem=record.error || record.cancelled;
      if(problem){
        meta.append(node('small',record.error?'error':'',record.status));
      }else if(!text && Number.isFinite(record.size)){
        meta.append(node('span','',size(record.size)));
      }
      if(record.time){
        const date=new Date(record.time);
        if(Number.isFinite(date.getTime())){
          const clock=[date.getHours(),date.getMinutes()].map(n=>String(n).padStart(2,'0')).join(':');
          const time=node('time','',clock);
          time.dateTime=date.toISOString();
          meta.append(time);
        }
      }
      summary.append(value,meta);
      if(!text)body.append(glyph);
      body.append(summary);
      row.append(body);
      if(url)value.classList.add('link');
      attachMenu(row,()=>{
        if(text)return textMenu(record.text,row);
        const actions=[];
        if(!problem && !row.classList.contains('unavailable') && (received||record.blob)){
          if(received)actions.push(['save','保存文件',()=>saveFile(record)]);
          actions.push(['preview','预览',()=>openReceived(record)],['open','打开',()=>openStoredFile(record)]);
        }
        if(!received && record.file && problem)actions.push(['retry','重试',()=>enqueueUploads([record.file])]);
        actions.push(['name','复制文件名',()=>copyValue(record.name)]);
        return actions;
      });
      if(!text){
        if(problem || (!received && !record.blob && canPreview(mimeOf(record.name))))unavailable(row,problem?record.status:'文件已失效');
        else if(received||record.blob)mountReceivedPreview(row,record);
      }
      return row;
    }
    const mountedRecords=new WeakMap();
    let lastTime=Math.max(0,...[textRecords,receivedFiles,sentFiles].map(list=>Number(list[0]?.time)||0));
    function timestamp(){return lastTime=Math.max(Date.now(),lastTime+1)}
    function renderHistory(){
      const rows=[
        ...textRecords.map(record=>({record,kind:'text',direction:record.direction})),
        ...receivedFiles.map(record=>({record,kind:'file',direction:'download'})),
        ...sentFiles.map(record=>({record,kind:'file',direction:'upload'}))
      ].sort((a,b)=>(a.record.time||0)-(b.record.time||0));
      // Keep mounted previews and user-expanded text intact as new rows arrive.
      let cursor=historyList.firstElementChild,previousDay='';
      const year=new Date().getFullYear();
      for(const {record,kind,direction} of rows){
        const date=record.time?new Date(record.time):null;
        const day=date && Number.isFinite(date.getTime())?date.toDateString():'';
        if(day && day!==previousDay){
          const prefix=date.getFullYear()===year?'':date.getFullYear()+'年';
          const label=prefix+(date.getMonth()+1)+'月'+date.getDate()+'日';
          if(!cursor?.classList.contains('day'))historyList.insertBefore(node('div','day',label),cursor);
          else{
            if(cursor.textContent!==label)cursor.textContent=label;
            cursor=cursor.nextElementSibling;
          }
        }
        previousDay=day;
        let element=mountedRecords.get(record);
        if(!element){
          element=renderRecord(record,kind,direction);
          mountedRecords.set(record,element);
        }
        if(cursor!==element)historyList.insertBefore(element,cursor);
        cursor=element.nextElementSibling;
      }
      while(cursor){const next=cursor.nextElementSibling;cursor.remove();cursor=next}
      emptyRecords.hidden=rows.length>0;
      if(!findBar.hidden)searchHistory(false);
      if(following)jumpToLatest();
    }
    function rememberTextTransfer(direction,id,text,status,error=false){
      const record={direction,id:String(id),text:String(text??''),status,error,time:timestamp()};
      const index=textRecords.findIndex(item=>item.id===record.id&&item.direction===direction);
      if(index>=0){
        mountedRecords.get(textRecords[index])?.remove();
        textRecords.splice(index,1);
      }
      textRecords.unshift(record);
      try{sessionStorage.setItem(textHistoryKey,JSON.stringify(textRecords))}catch{}
      renderHistory();
    }
    function rememberFile(task,received,status,error,cancelled){
      const list=received?receivedFiles:sentFiles;
      const record={id:String(task.id||newBatchID()),name:task.file?.name||task.name||'文件',size:task.file?.size??task.size,
                    time:timestamp(),status,error,cancelled};
      if(received)record.blob=task.blob;
      else if(error||cancelled)record.file=task.file;
      else if(task.file instanceof Blob && canPreview(mimeOf(record.name)))record.blob=task.file;
      const index=list.findIndex(item=>item.id===record.id);
      if(index>=0){
        mountedRecords.get(list[index])?.remove();
        for(const url of Object.values(list[index].urls||{}))URL.revokeObjectURL(url);
        list.splice(index,1);
      }
      list.unshift(record);
      try{
        sessionStorage.setItem(received?receivedKey:sentKey,JSON.stringify(list.map(({id,name,size,time,status,error,cancelled})=>
          ({id,name,size,time,status,error,cancelled}))));
      }catch{}
      renderHistory();
    }
    renderHistory();
    """#
}

extension TransferWebList {
    private static let messageMenus = #"""
    const messageMenu=document.getElementById('messageMenu'),feedback=document.getElementById('messageFeedback');
    let feedbackTimer;
    async function copyValue(value){
      try{await copyText(value);feedback.textContent='已复制'}catch{feedback.textContent='复制失败'}
      clearTimeout(feedbackTimer);feedback.hidden=false;
      feedbackTimer=setTimeout(()=>feedback.hidden=true,1600);
    }
    function textMenu(value,row){
      const url=linkURL(value);
      const actions=[['copy','复制',()=>copyValue(value)]];
      if(row)actions.push(['expand',row.classList.contains('expanded')?'收起':'查看全文',()=>{
        following=false;row.classList.toggle('expanded');row.scrollIntoView({block:'nearest'});
      }]);
      if(url)actions.push(['link','打开链接',()=>window.open(url,'_blank','noopener,noreferrer')]);
      return actions;
    }
    // Some touch browsers synthesize a click under the finger when a long press ends.
    let ignoreRelease=false;
    document.addEventListener('pointerdown',()=>{ignoreRelease=false},true);
    messageMenu.addEventListener('click',event=>{
      if(ignoreRelease && event.detail){
        event.preventDefault();event.stopImmediatePropagation();ignoreRelease=false;
      }
    },true);
    messageMenu.onclick=event=>{if(event.target===messageMenu)messageMenu.close()};
    function attachMenu(row,actions){
      row.tabIndex=0;row.setAttribute('aria-haspopup','dialog');
      let timer,x,y;
      function clear(){clearTimeout(timer)}
      function show(left,top){
        clear();
        if(messageMenu.open||!row.isConnected)return;
        const items=actions();
        if(!items.length)return;
        messageMenu.replaceChildren();
        for(const [key,title,run] of items){
          const button=node('button','',title);button.dataset.action=key;
          button.onclick=event=>{event.stopPropagation();messageMenu.close();run()};
          messageMenu.append(button);
        }
        messageMenu.showModal();
        const width=window.visualViewport?.width||innerWidth,height=window.visualViewport?.height||innerHeight;
        const rect=messageMenu.getBoundingClientRect();
        messageMenu.style.left=Math.max(8,Math.min(left,width-rect.width-8))+'px';
        messageMenu.style.top=Math.max(8,Math.min(top,height-rect.height-8))+'px';
      }
      row.oncontextmenu=event=>{
        event.preventDefault();
        if(event.pointerType==='touch')ignoreRelease=true;
        show(event.clientX,event.clientY);
      };
      row.onkeydown=event=>{
        if(event.key==='Enter' && row.classList.contains('ready')){
          event.preventDefault();row.querySelector('.record-body').click();return;
        }
        if(event.key==='ContextMenu'||(event.key==='F10'&&event.shiftKey)||event.key==='Enter'||event.key===' '){
          event.preventDefault();
          const rect=row.getBoundingClientRect();show(rect.left+20,rect.top+20);
        }
      };
      row.onpointerdown=event=>{
        clear();
        if(event.pointerType!=='touch'||!event.isPrimary)return;
        x=event.clientX;y=event.clientY;
        timer=setTimeout(()=>{ignoreRelease=true;show(x,y)},490);
      };
      row.onpointermove=event=>{if(Math.hypot(event.clientX-x,event.clientY-y)>9)clear()};
      row.onpointerup=row.onpointercancel=row.onpointerleave=clear;
    }
    attachMenu(uploadTask,()=>{
      if(activeTextSend)return textMenu(activeTextSend.text);
      const task=activeUpload;
      return task?[['cancel','取消传输',()=>cancelUpload(task)]]:[];
    });
    attachMenu(downloadTask,()=>{
      const task=activeDownload;
      if(!task)return [];
      const actions=[['cancel','取消传输',()=>cancelDownload(task)]];
      if(task.needsSave)actions.unshift(['save','保存文件',()=>{if(task===activeDownload)saveFile(task)}]);
      return actions;
    });
    """#
}
