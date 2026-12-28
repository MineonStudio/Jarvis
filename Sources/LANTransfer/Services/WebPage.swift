import Foundation

enum WebPage {
    static let html = #"""
    <!doctype html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
      <meta name="color-scheme" content="light dark">
      <title>文件传输</title>
      \#(TransferWebApp.head)
      <style>
        \#(TransferWebList.style)
        .scrim{position:fixed;inset:0;display:grid;place-items:center;background:rgba(0,0,0,.48);padding:20px;z-index:10}.scrim[hidden]{display:none}
        .preview-box{width:min(100%,720px);max-height:min(90vh,840px);display:flex;flex-direction:column;background:Canvas;color:CanvasText;border:1px solid var(--line);border-radius:22px;box-shadow:0 18px 60px rgba(0,0,0,.25);overflow:hidden}.preview-bar{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:14px 16px;border-bottom:1px solid var(--line)}.preview-bar span{font-size:14px;font-weight:650;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.preview-body{min-height:240px;display:grid;place-items:center;padding:16px;overflow:auto}.preview-body img,.preview-body video{max-width:100%;max-height:70vh}.preview-body iframe{width:100%;height:70vh;border:0;background:Canvas}
        @media(prefers-reduced-motion:reduce){*,*::after{animation:none!important;transition:none!important}}
      </style>
    </head>
    <body>
      <main>
        \#(TransferWebList.toolbar)
        <section class="transfers" aria-label="消息记录" tabindex="0">
          <div class="timeline">
          \#(TransferWebList.records)
          <div id="uploadTask" class="task" role="status" aria-live="polite">
            <div class="task-head"><strong id="uploadName"></strong><span id="uploadPercent">0%</span></div>
            <div class="rail"><div id="uploadFill" class="fill"></div></div>
            <div id="uploadText" class="text-content" hidden><pre id="uploadTextOriginal"></pre></div>
            <div class="task-foot"><span id="uploadState"></span></div>
          </div>
          <div id="uploadNotice" class="notice" role="status" aria-live="polite"></div>
          <div id="downloadTask" class="task" role="status" aria-live="polite">
            <div class="task-head"><strong id="downloadName"></strong><span id="downloadPercent">0%</span></div>
            <div class="rail"><div id="downloadFill" class="fill"></div></div>
            <div class="task-foot"><span id="downloadState"></span></div>
          </div>
          <div id="downloadNotice" class="notice" role="status" aria-live="polite"></div>
          </div>
        </section>
        <footer class="composer" aria-label="发送到 Mac">
          <span id="messageFeedback" hidden role="status"></span>
          <button id="latest" hidden><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 4v16m-7-7 7 7 7-7"/></svg>回到最新</button>
          <label id="pickLabel" class="pick" for="picker" tabindex="0" role="button" aria-label="选择文件，可多选" title="选择文件，可多选">
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M12 5v14"/></svg>
          </label>
          <input id="picker" type="file" multiple>
          <div class="text-composer">
            <input id="textInput" type="text" maxlength="30000" placeholder="输入文本或链接" aria-label="输入要传输的文本或链接" autocomplete="off">
            <button id="sendText" class="send-text" type="button" aria-label="发送文本" disabled><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 20V4M5 11l7-7 7 7"/></svg></button>
          </div>
        </footer>
      </main>
      <dialog id="messageMenu" aria-label="消息操作"></dialog>
      <dialog id="options" aria-label="连接选项">
        <h2>连接选项</h2>
        <p>每次最多发送 50 个文件，单个文件上限 2 GB。</p>
        \#(TransferWebApp.installButton)
        <button id="forget" type="button">断开并忘记此设备</button>
        <form method="dialog"><button type="submit">关闭</button></form>
      </dialog>
      \#(TransferWebApp.installHelp)
      <div id="filePreview" class="scrim" hidden>
        <div class="preview-box" role="dialog" aria-modal="true" aria-labelledby="previewName">
          <div class="preview-bar"><span id="previewName"></span><div class="task-actions"><button id="previewOpen" class="button" type="button">打开</button><button id="closePreview" class="button secondary" type="button">关闭</button></div></div>
          <div class="preview-body">
            <img id="previewImage" alt="" hidden>
            <video id="previewVideo" controls playsinline hidden></video>
            <iframe id="previewFrame" title="文件预览" hidden></iframe>
            <p id="previewFallback" hidden>此文件无法在页面中预览</p>
          </div>
        </div>
      </div>
      <script>
        const picker=document.getElementById('picker'),pickLabel=document.getElementById('pickLabel'),uploadTask=document.getElementById('uploadTask'),uploadNotice=document.getElementById('uploadNotice'),downloadTask=document.getElementById('downloadTask'),downloadNotice=document.getElementById('downloadNotice'),filePreview=document.getElementById('filePreview'),textInput=document.getElementById('textInput'),sendTextButton=document.getElementById('sendText');
        async function apiFetch(url,options){
          const response=await fetch(url,options);
          if(response.status===401) location.replace('/');
          return response;
        }
        const maxFileBytes=2*1073741824,previewLimit=32*1024*1024;
        const textHistoryKey='jarvis.file-transfer.text-history:'+location.host+':{{HISTORY_SCOPE}}';
        let textRecords=[];
        try{const saved=JSON.parse(sessionStorage.getItem(textHistoryKey)||'[]');if(Array.isArray(saved))textRecords=saved.filter(item=>item&&typeof item.id==='string'&&typeof item.text==='string'&&['upload','download'].includes(item.direction))}catch{}
        let activeUpload=null,activeDownload=null,activeTextSend=null,checkingOffer=false,acceptingText=false,receivedOfferID=null,lastPreviewUrl=null,uploadQueue=[],acceptedDownloadBatch=null,maxBatch=50;
        const receivedKey='jarvis.file-transfer.received:'+location.host+':{{HISTORY_SCOPE}}';
        let receivedFiles=[],previewRecord=null;
        try{const saved=JSON.parse(sessionStorage.getItem(receivedKey)||'[]');if(Array.isArray(saved))receivedFiles=saved.filter(item=>item&&typeof item.id==='string'&&typeof item.name==='string')}catch{}
        const forget=document.getElementById('forget');
        forget.onclick=async()=>{
          if(!confirm('断开此设备？下次连接时需要重新输入连接码。'))return;
          forget.disabled=true;
          try{
            const response=await fetch('/api/pair',{method:'POST',headers:{'X-Jarvis-Action':'forget'},cache:'no-store',redirect:'error'});
            if(!response.ok)throw Error();
            try{sessionStorage.removeItem(textHistoryKey);sessionStorage.removeItem(receivedKey);sessionStorage.removeItem(sentKey)}catch{}
            location.replace('/');
          }catch{forget.disabled=false;alert('未能断开，请确认 Mac 正在共享后重试。')}
        };
        const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
        function size(n){if(n<1000)return n+' B';if(n<1000000)return Math.round(n/1000)+' KB';if(n<1000000000)return(n/1000000).toFixed(1)+' MB';return(n/1000000000).toFixed(2)+' GB'}
        function syncSendControls(){const locked=!!(activeUpload||activeDownload||activeTextSend||acceptingText||acceptedDownloadBatch);picker.disabled=locked;textInput.disabled=locked;pickLabel.classList.toggle('disabled',locked);pickLabel.setAttribute('aria-disabled',String(locked));sendTextButton.disabled=locked||!textInput.value.trim()}
        function setTask(prefix,name,status,ratio){document.getElementById(prefix+'Name').textContent=name;document.getElementById(prefix+'State').textContent=status;const pct=Math.max(0,Math.min(100,Math.round(ratio*100)));document.getElementById(prefix+'Percent').textContent=pct+'%';document.getElementById(prefix+'Fill').style.width=pct+'%'}
        function linkURL(text){try{const url=new URL(text.trim());return ['http:','https:'].includes(url.protocol)?url.href:null}catch{return null}}
        function clearTextTransfer(){document.getElementById('uploadText').hidden=true;document.getElementById('uploadTextOriginal').textContent=''}
        function showTextTransfer(text){document.getElementById('uploadTextOriginal').textContent=text;document.getElementById('uploadText').hidden=false}
        \#(TransferWebList.script)
        async function copyText(value){if(navigator.clipboard?.writeText){try{await navigator.clipboard.writeText(value);return}catch{}}const field=document.createElement('textarea');field.value=value;field.style.position='fixed';field.style.opacity='0';document.body.append(field);field.select();const copied=document.execCommand('copy');field.remove();if(!copied)throw Error('复制失败')}
        function notice(text,error=false){uploadNotice.textContent=text;uploadNotice.className='notice '+(error?'error':'good')}
        function receiveNotice(text,error=false){downloadNotice.textContent=text;downloadNotice.className='notice '+(error?'error':'good')}
        function fileUrl(id,inline=false){return '/api/file?id='+encodeURIComponent(id)+(inline?'&inline=1':'')}
        function mimeOf(name,fallback){const dot=String(name||'').lastIndexOf('.');const ext=dot>0?name.slice(dot+1).toLowerCase():'';return ({avif:'image/avif',bmp:'image/bmp',tiff:'image/tiff',tif:'image/tiff',png:'image/png',jpg:'image/jpeg',jpeg:'image/jpeg',gif:'image/gif',webp:'image/webp',svg:'image/svg+xml',heic:'image/heic',heif:'image/heif',txt:'text/plain',text:'text/plain',md:'text/plain',csv:'text/plain',log:'text/plain',json:'application/json',pdf:'application/pdf',webm:'video/webm',mkv:'video/x-matroska',avi:'video/x-msvideo',mp4:'video/mp4',mov:'video/quicktime',m4v:'video/mp4',mp3:'audio/mpeg',m4a:'audio/mp4',aac:'audio/aac',flac:'audio/flac',ogg:'audio/ogg',wav:'audio/wav'}[ext])||fallback||'application/octet-stream'}
        function hidePreviewMedia(){['previewImage','previewVideo','previewFrame','previewFallback'].forEach(id=>document.getElementById(id).hidden=true);const video=document.getElementById('previewVideo');video.pause();video.removeAttribute('src');video.load();document.getElementById('previewImage').removeAttribute('src');document.getElementById('previewFrame').removeAttribute('src')}
        function closePreview(){previewRecord=null;filePreview.hidden=true;hidePreviewMedia();if(lastPreviewUrl){URL.revokeObjectURL(lastPreviewUrl);lastPreviewUrl=null}}
        function showUpload(file,item){clearTextTransfer();uploadTask.classList.add('visible');uploadTask.classList.remove('error');picker.disabled=true;const label=item&&item.count>1?item.index+'/'+item.count+' · '+file.name:file.name;setTask('upload',label,'正在发送 · '+size(file.size),0)}
        function finishUpload(text,error=false){
          const task=activeUpload;
          if(!task)return;
          task.finished=true;
          const cancelled=text==='已取消', stopBatch=cancelled||(error&&!task.sending);
          if(stopBatch)uploadQueue.length=0;
          activeUpload=null;
          uploadTask.classList.remove('visible');
          rememberFile(task,false,text,error&&!cancelled,cancelled);
          const next=uploadQueue.shift();
          if(next){offerQueuedUpload(next);return}
          picker.value='';syncSendControls();notice('');
        }
        async function post(url){return apiFetch(url,{method:'POST',cache:'no-store'})}
        function enqueueUploads(files){
          if(activeUpload||activeDownload||activeTextSend||acceptingText||acceptedDownloadBatch){notice('当前有传输任务',true);return}
          notice('');
          const list=[...files],ready=list.filter(file=>file.size<=maxFileBytes).slice(0,maxBatch);
          if(list.some(file=>file.size>maxFileBytes))notice('超过 2 GB 的文件已跳过',true);
          else if(list.length>ready.length)notice('一次最多发送 50 个文件',true);
          if(!ready.length)return;
          const batch=ready.length>1?newBatchID():'';
          const names=ready.map(file=>file.name),packed=JSON.stringify(names);
          uploadQueue=ready.map((file,index)=>({file,batch,index:index+1,count:ready.length,names:index===0&&packed.length<=6000?names:null}));
          offerQueuedUpload(uploadQueue.shift());
        }
        function offerQueuedUpload(item){
          const file=item.file,task={id:null,file,xhr:null,finished:false,sending:false};activeUpload=task;syncSendControls();showUpload(file,item);
          const listed=item.names?'&names='+encodeURIComponent(JSON.stringify(item.names)):'';
          const extra=item.batch?'&batch='+encodeURIComponent(item.batch)+'&index='+item.index+'&count='+item.count+listed:'';
          post('/api/offer-upload?name='+encodeURIComponent(file.name)+'&size='+file.size+extra).then(async response=>{if(!response.ok)throw Error(response.status===409?'当前有传输任务':'发送失败');task.id=(await response.json()).id;if(activeUpload!==task){await post('/api/cancel?id='+encodeURIComponent(task.id));return}sendUpload(task);watchUpload(task)}).catch(error=>{if(activeUpload===task)finishUpload(error.message||'发送失败',true)});
        }
        pickLabel.onkeydown=event=>{if(event.key==='Enter'||event.key===' '){event.preventDefault();picker.click()}};
        picker.onchange=()=>{const files=picker.files?[...picker.files]:[];picker.value='';if(files.length)enqueueUploads(files)};
        textInput.oninput=syncSendControls;
        textInput.onkeydown=event=>{if(event.key==='Enter'&&!event.isComposing){event.preventDefault();sendText()}};
        async function sendText(){
          const text=textInput.value;if(!text.trim()||activeUpload||activeDownload||activeTextSend||acceptingText||acceptedDownloadBatch)return;
          const task={id:null,localID:'local-'+Date.now().toString(36)+'-'+Math.random().toString(36).slice(2),finished:false,text};activeTextSend=task;syncSendControls();uploadTask.classList.add('visible');uploadTask.classList.remove('error');showTextTransfer(text);setTask('upload','文本消息','正在发送',0);notice('');
          try{const response=await apiFetch('/api/offer-text',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({text})});if(!response.ok)throw Error(response.status===409?'当前有传输任务':'发送失败');task.id=(await response.json()).id;textInput.value='';finishTextSend(task,'已发送')}catch(error){finishTextSend(task,error.message||'发送失败',true)}
        }
        sendTextButton.onclick=sendText;
        function finishTextSend(task,status,error=false){
          if(activeTextSend!==task)return;activeTextSend=null;
          rememberTextTransfer('upload',task.id||task.localID,task.text,status,error);
          uploadTask.classList.remove('visible');clearTextTransfer();syncSendControls();notice('');
        }
        function sendUpload(task){
          if(task.sending||task.finished)return;task.sending=true;const label=document.getElementById('uploadName').textContent||task.file.name;setTask('upload',label,'正在发送',0);
          const xhr=new XMLHttpRequest();task.xhr=xhr;
          xhr.open('PUT','/api/upload?name='+encodeURIComponent(task.file.name)+'&id='+encodeURIComponent(task.id));
          xhr.upload.onprogress=e=>{if(e.lengthComputable)setTask('upload',label,'正在发送',e.loaded/e.total)};
          xhr.onload=()=>{if(task.finished)return;if(xhr.status===401){location.replace('/');return}if(xhr.status===201)finishUpload('已发送：'+task.file.name);else finishUpload(xhr.responseText||'发送失败',true)};
          xhr.onerror=()=>{if(!task.finished)finishUpload('连接中断',true)};
          xhr.onabort=()=>{if(!task.finished)finishUpload('已取消',true)};
          xhr.send(task.file);
        }
        async function watchUpload(task){
          let failures=0;
          while(activeUpload===task&&!task.finished){await wait(500);if(activeUpload!==task)return;try{
            const response=await apiFetch('/api/transfer?id='+encodeURIComponent(task.id),{cache:'no-store'});if(!response.ok)throw Error();const progress=await response.json();if(activeUpload!==task||task.finished)return;failures=0;
            if(progress.status==='失败'||progress.status==='已取消'){task.finished=true;task.xhr?.abort();finishUpload(progress.detail||progress.status,true);return}
          }catch{if(++failures>20){task.finished=true;task.xhr?.abort();finishUpload('连接中断',true);return}}}
        }
        async function cancelUpload(task){if(!task||task!==activeUpload)return;task.finished=true;if(task.id)try{await post('/api/cancel?id='+encodeURIComponent(task.id))}catch{}task.xhr?.abort();if(task===activeUpload)finishUpload('已取消')}
        async function receiveText(offer){
          acceptingText=true;syncSendControls();
          rememberTextTransfer('download',offer.id,offer.text,'已接收');
          try{
            const response=await post('/api/accept-text?id='+encodeURIComponent(offer.id));
            if(!response.ok)throw Error();
          }catch{
            receivedOfferID=null;
            rememberTextTransfer('download',offer.id,offer.text,'已收到，回执发送失败',true);
          }finally{acceptingText=false;syncSendControls()}
        }
        async function checkOffer(){
          if(checkingOffer||activeUpload||activeDownload||activeTextSend||acceptingText)return;
          checkingOffer=true;
          const controller=new AbortController(),timeout=setTimeout(()=>controller.abort(),5000);
          const badge=document.querySelector('.connected');
          try{
            const response=await apiFetch('/api/offer',{cache:'no-store',signal:controller.signal});
            if(!response.ok)throw Error();
            applyTheme(response.headers.get('X-Jarvis-Accent'));
            badge.textContent='已连接';badge.style.color='';
            if(response.status===204){receivedOfferID=null;if(acceptedDownloadBatch){acceptedDownloadBatch=null;syncSendControls()}return}
            const offer=await response.json();
            if(!offer.id||offer.id===receivedOfferID||activeUpload||activeDownload||activeTextSend)return;
            receivedOfferID=offer.id;
            if(offer.type==='text')await receiveText(offer);
            else startFileDownload(offer);
          }catch{badge.textContent='正在重连';badge.style.color='GrayText'}
          finally{clearTimeout(timeout);checkingOffer=false}
        }
        window.addEventListener('online',checkOffer);
        document.addEventListener('visibilitychange',()=>{if(!document.hidden)checkOffer()});
        setInterval(checkOffer,700);checkOffer();
        function newBatchID(){const bytes=new Uint8Array(16);if(globalThis.crypto?.getRandomValues)crypto.getRandomValues(bytes);else for(let i=0;i<16;i++)bytes[i]=Math.random()*256|0;bytes[6]=bytes[6]&15|64;bytes[8]=bytes[8]&63|128;const hex=Array.from(bytes,value=>value.toString(16).padStart(2,'0')).join('');return hex.slice(0,8)+'-'+hex.slice(8,12)+'-'+hex.slice(12,16)+'-'+hex.slice(16,20)+'-'+hex.slice(20)}
        function objectURL(record,type){const key=type||'application/octet-stream';record.urls=record.urls||{};if(record.urls[key])return record.urls[key];const blob=!record.blob||record.blob.type===key?record.blob:record.blob.slice(0,record.blob.size,key);record.urls[key]=URL.createObjectURL(blob);return record.urls[key]}
        \#(TransferWebPreview.script)
        function typeFromBytes(bytes){if(bytes.length>=8&&bytes[0]===0x89&&bytes[1]===0x50&&bytes[2]===0x4e&&bytes[3]===0x47)return 'image/png';if(bytes.length>=3&&bytes[0]===0xff&&bytes[1]===0xd8&&bytes[2]===0xff)return 'image/jpeg';if(bytes.length>=6&&bytes[0]===0x47&&bytes[1]===0x49&&bytes[2]===0x46)return 'image/gif';if(bytes.length>=12&&bytes[0]===0x52&&bytes[1]===0x49&&bytes[2]===0x46&&bytes[3]===0x46&&bytes[8]===0x57&&bytes[9]===0x45&&bytes[10]===0x42&&bytes[11]===0x50)return 'image/webp';const head=new TextDecoder().decode(bytes.slice(0,16));if(head.startsWith('%PDF'))return 'application/pdf';if(!bytes.includes(0)&&bytes.length&&bytes.filter(value=>value===9||value===10||value===13||(value>=32&&value<127)).length/bytes.length>0.9)return 'text/plain';return ''}
        function canPreview(type){return type.startsWith('image/')||type.startsWith('video/')||type.startsWith('audio/')||type==='application/pdf'||type.startsWith('text/')||type==='application/json'}
        function showPreview(name,type,url){hidePreviewMedia();document.getElementById('previewName').textContent=name;if(type.startsWith('image/')){const img=document.getElementById('previewImage');img.src=url;img.hidden=false}else if(type.startsWith('video/')||type.startsWith('audio/')){const media=document.getElementById('previewVideo');media.src=url;media.hidden=false}else if(type==='application/pdf'||type.startsWith('text/')||type==='application/json'){const frame=document.getElementById('previewFrame');frame.src=url;frame.hidden=false}else{document.getElementById('previewFallback').hidden=false}filePreview.hidden=false;receiveNotice('')}
        function openStoredFile(record){try{if(record.blob){const type=record.sniffed||mimeOf(record.name);if(type==='image/svg+xml'){openReceived(record);return}window.open(objectURL(record,type),'_blank','noopener,noreferrer');return}const link=document.createElement('a');link.href=fileUrl(record.id,true);link.target='_blank';link.rel='noopener';document.body.append(link);link.click();link.remove()}catch(error){receiveNotice(error.message||'打开失败',true)}}
        function saveFile(record){
          const link=document.createElement('a');
          link.href=record.blob?objectURL(record,'application/octet-stream'):fileUrl(record.id);
          link.download=record.name||'文件';document.body.append(link);link.click();link.remove();
        }
        function startFileDownload(offer){
          if(offer.batchID&&Number(offer.batchCount)>1)acceptedDownloadBatch=offer.batchID;
          const label=Number(offer.batchCount)>1?offer.batchIndex+'/'+offer.batchCount+' · '+offer.name:offer.name;
          const task={id:offer.id,name:offer.name,size:offer.size,label,finished:false,batchIndex:Number(offer.batchIndex)||0,
                      batchCount:Number(offer.batchCount)||0,controller:new AbortController(),browserStarted:false,
                      pulling:false,bytesReady:false,serverDone:false,blob:null,fallback:null};
          activeDownload=task;syncSendControls();
          downloadTask.classList.add('visible');downloadTask.classList.remove('error');
          receiveNotice('');setTask('download',label,'正在接收',0);
          task.fallback=setTimeout(()=>pullDownload(task),2000);
          watchDownload(task);
          try{saveFile(offer)}catch{pullDownload(task)}
        }
        async function pullDownload(task){
          if(task!==activeDownload||task.pulling||task.finished||task.browserStarted)return;
          // A blocked system download is not a successful transfer. Never stream a large file into a discard loop.
          if(task.size>previewLimit){
            task.needsSave=true;
            receiveNotice('若浏览器未开始下载，请长按或右键点击传输任务，选择“保存文件”。');
            return;
          }
          task.pulling=true;
          try{
            const response=await apiFetch(fileUrl(task.id),{cache:'no-store',signal:task.controller.signal});
            if(!response.ok)throw Error('接收失败');
            task.blob=await response.blob();
            task.bytesReady=true;
            noteDownloadReady(task);
          }catch(error){
            if(task.finished||error?.name==='AbortError'||activeDownload!==task)return;
            finishDownload(task,'接收失败',true);
          }
        }
        function noteDownloadReady(task){if(activeDownload!==task||task.finished||!task.serverDone)return;if(task.pulling&&!task.bytesReady&&!task.browserStarted)return;finishDownload(task,'传输已完成')}
        function finishDownload(task,status,error=false){
          if(activeDownload!==task)return;
          clearTimeout(task.fallback);task.controller?.abort();
          const cancelled=status==='已取消',received=!error&&!cancelled;
          const batchContinues=received&&task.batchCount>1&&task.batchIndex<task.batchCount;
          if(!batchContinues)acceptedDownloadBatch=null;
          task.finished=true;activeDownload=null;syncSendControls();
          downloadTask.classList.remove('visible');
          rememberFile(task,true,status,error&&!cancelled,cancelled);
          if(task.needsSave)receiveNotice('');
          if(batchContinues)checkOffer();
          if(!received)receivedOfferID=null;
        }
        document.getElementById('previewOpen').onclick=()=>{if(previewRecord)openStoredFile(previewRecord)};
        document.getElementById('closePreview').onclick=closePreview;
        document.addEventListener('keydown',event=>{if(event.key==='Escape'&&!filePreview.hidden)closePreview()});
        filePreview.addEventListener('click',event=>{if(event.target===filePreview)closePreview()});
        async function watchDownload(task){let failures=0;for(let i=0;i<900&&activeDownload===task;i++){await wait(500);if(activeDownload!==task)return;try{const response=await apiFetch('/api/transfer?id='+encodeURIComponent(task.id),{cache:'no-store'});if(!response.ok)throw Error();const progress=await response.json();if(activeDownload!==task||task.finished)return;failures=0;setTask('download',task.label||task.name,progress.status,progress.total?progress.done/progress.total:0);if(!task.pulling&&(progress.status==='传输中'||Number(progress.done)>0)){task.browserStarted=true;if(task.needsSave){receiveNotice('');task.needsSave=false}clearTimeout(task.fallback)}if(progress.status==='已完成'){clearTimeout(task.fallback);task.serverDone=true;if(!task.pulling)task.browserStarted=true;noteDownloadReady(task);return}if(progress.status==='失败'||progress.status==='已取消'){finishDownload(task,progress.detail||progress.status,true);return}}catch{if(++failures>20){finishDownload(task,'连接中断',true);return}}}if(activeDownload===task)finishDownload(task,'等待超时',true)}
        async function cancelDownload(task){if(!task||task!==activeDownload)return;clearTimeout(task.fallback);task.controller?.abort();acceptedDownloadBatch=null;try{await post('/api/cancel?id='+encodeURIComponent(task.id))}catch{}finishDownload(task,'已取消')}
      </script>
    </body>
    </html>
    """#
}
