/// Inline file previews and the full viewer share the same record and error state.
enum TransferWebPreview {
    static let script = #"""
    function unavailable(row,label='文件已失效'){
      row.classList.remove('ready');row.classList.add('attachment','unavailable');
      const body=row.querySelector('.record-body'),glyph=row.querySelector('.glyph');
      body.onclick=null;body.removeAttribute('title');
      glyph.innerHTML='<svg viewBox="0 0 32 32"><rect x="3" y="5" width="26" height="22" rx="4"/><circle cx="11" cy="12" r="2.5"/><path d="m4 24 7-7 4 4 6-7 7 7"/></svg>';
      const meta=row.querySelector('.metadata'),time=meta.querySelector('time');
      meta.replaceChildren();
      const status=node('small','',label);
      if(row.classList.contains('visual-media'))glyph.append(status);
      else meta.append(status);
      if(time)meta.append(time);
    }
    function enablePreview(row,record){
      row.classList.add('ready');
      if(following)jumpToLatest();
      const body=row.querySelector('.record-body');
      body.title='查看 '+record.name;
      body.onclick=event=>{
        if(messageMenu.open || (ignoreRelease && event.detail))return;
        openReceived(record);
      };
    }
    function mountImagePreview(row,record,type){
      const glyph=row.querySelector('.glyph'),img=node('img');
      const video=type.startsWith('video/');
      const useThumbnail=video || type==='application/pdf' || /heic|heif|tiff/.test(type) || (!record.blob && record.size>previewLimit);
      img.alt='';img.loading='lazy';img.decoding='async';
      img.onerror=()=>unavailable(row,'无法预览');
      img.onload=()=>{
        if(video)glyph.append(node('span','play','▶'));
        enablePreview(row,record);
      };
      glyph.replaceChildren(img);
      img.src=useThumbnail?'/api/thumbnail?id='+encodeURIComponent(record.id):
        record.blob?objectURL(record,type):fileUrl(record.id,true);
    }
    async function readPrefix(record,length){
      if(record.blob)return record.blob.slice(0,length);
      if(!record.size)return new Blob([]);
      const range=length===4096?'bytes=0-4095':'bytes=0-511';
      const response=await apiFetch(fileUrl(record.id,true),{cache:'no-store',headers:{Range:range}});
      if(!response.ok)throw Error('文件已失效');
      return response.blob();
    }
    async function sniffedType(record){
      const type=record.sniffed||mimeOf(record.name);
      if(type!=='application/octet-stream')return type;
      const bytes=new Uint8Array(await (await readPrefix(record,512)).arrayBuffer());
      record.sniffed=typeFromBytes(bytes)||type;
      return record.sniffed;
    }
    function mountAudio(row,record,type){
      const audio=new Audio();
      audio.preload='metadata';
      audio.onerror=()=>unavailable(row,'无法预览');
      audio.onloadedmetadata=()=>{
        const duration=Math.floor(audio.duration);
        const label=Number.isFinite(duration)?Math.floor(duration/60)+':'+String(duration%60).padStart(2,'0'):'音频';
        row.querySelector('.glyph').replaceChildren(node('span','audio','▶  '+label));
        enablePreview(row,record);
      };
      audio.src=record.blob?objectURL(record,type):fileUrl(record.id,true);
    }
    async function mountReceivedPreview(row,record){
      try{
        const type=await sniffedType(record);
        if(!canPreview(type))return;
        row.classList.add('attachment');
        markVisualMedia(row,type);
        if(type.startsWith('text/')||type==='application/json'){
          const text=await (await readPrefix(record,4096)).text();
          row.querySelector('.glyph').replaceChildren(node('pre','excerpt',text.slice(0,320)||'空文件'));
          enablePreview(row,record);
        }else if(type.startsWith('audio/'))mountAudio(row,record,type);
        else mountImagePreview(row,record,type);
      }catch{unavailable(row)}
    }
    async function openReceived(record){
      const row=mountedRecords.get(record);
      previewRecord=record;
      try{
        const type=await sniffedType(record);
        if(!record.blob){
          const response=await apiFetch(fileUrl(record.id,true),{method:'HEAD',cache:'no-store'});
          if(!response.ok)throw Error('文件已失效');
        }
        if(previewRecord!==record)return;
        const fallback=row?.querySelector('.glyph img')?.src;
        if(type==='application/pdf' && navigator.pdfViewerEnabled===false && fallback){
          showPreview(record.name,'image/png',fallback);return;
        }
        if(!canPreview(type)){showPreview(record.name,'','');return}
        showPreview(record.name,type,record.blob?objectURL(record,type):fileUrl(record.id,true));
      }catch{
        if(row)unavailable(row);
        if(previewRecord===record)closePreview();
      }
    }
    function previewError(event){
      if(!previewRecord||filePreview.hidden||event.target.hidden)return;
      const row=mountedRecords.get(previewRecord);
      const fallback=row?.querySelector('.glyph img')?.src;
      if(fallback && event.target.src!==fallback){
        showPreview(previewRecord.name,'image/png',fallback);return;
      }
      if(row)unavailable(row,'无法预览');
      closePreview();
    }
    document.getElementById('previewImage').onerror=previewError;
    document.getElementById('previewVideo').onerror=previewError;
    """#
}
