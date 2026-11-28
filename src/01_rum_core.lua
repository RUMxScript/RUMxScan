-- =====================================================================
-- RUM CORE (V10 UNIFIED): MOT bo ha tang dung chung cho Scanner / V7 / V8 / Master DB / V9 / AI.
--   Util    : utc, JSON, hash, stable, mergeInto (truoc day nhan ban o 3 module)
--   Storage : MOT cua duy nhat cho file (kiem tra kha dung, retry, readback, redact, thong ke)
--   Config  : MOT file RUM_CONFIG.json, chia namespace scanner / policy / ai (+ doc file V10 cu)
--   State   : MOT file RUM_STATE_<PlaceId>.json, moi module dang ky provider save/load, ghi gop (debounce)
--   Bus     : su kien noi bo (scan:done, playtest:stop, analysis:done) de dong bo quy trinh
--   Metrics : dem thao tac RUM xu ly vs AI (muc tieu 80/20)
--   Tests   : bo kiem thu hoi quy chay-tai-runtime. Chua bam chay = chua co ket qua; khong tu bao PASS.
-- =====================================================================
local RUM=(function()
local C={VERSION="11.0-unified"}
local HttpService=game:GetService("HttpService")
local PLACE=tostring(game.PlaceId)
C.PLACE=PLACE

-- ---------- Util ----------
local U={}
function U.utc() return os.date("!%Y-%m-%dT%H:%M:%SZ") end
function U.jenc(v) local ok,r=pcall(function() return HttpService:JSONEncode(v) end);if ok then return r end;return nil end
function U.jdec(s) local ok,r=pcall(function() return HttpService:JSONDecode(s) end);if ok then return r end;return nil end
function U.count(t) local n=0;for _ in pairs(t or {}) do n=n+1 end;return n end
-- doc chung: nhieu nguoi doc cung luc dung chung 1 lan doc neu ban doc con moi (<maxAge) va duoc lay sau moc notBefore
function U.sharedReader(read,clock,maxAge)
    local cache={t=-1e9}
    local R={taken=0,shared=0}
    function R.get(notBefore)
        local now=clock()
        if cache.s~=nil and cache.t>=(notBefore or -1e9) and now-cache.t<maxAge then
            R.shared=R.shared+1
            return cache.s
        end
        local v=read()
        cache={t=now,s=v}
        R.taken=R.taken+1
        return v
    end
    function R.seed(v,t) cache={t=t,s=v};R.taken=R.taken+1 end
    return R
end
function U.clip(s,n) s=tostring(s or "");if #s>n then return s:sub(1,n) end;return s end
function U.hash(s)
    s=tostring(s)
    local h1,h2=2166136261,84696351
    for i=1,#s do
        local b=string.byte(s,i)
        h1=bit32.bxor(h1,b);h1=(bit32.lshift(h1,24)+h1*403)%4294967296
        h2=bit32.bxor(h2,b);h2=(bit32.lshift(h2,24)+h2*403)%4294967296
    end
    return string.format("%08x%08x",h1,h2)
end
local VOLATILE={generatedAtUtc=true,builtAtUtc=true,analysisSeconds=true,sessionId=true,elapsed=true}
function U.stable(v,depth)
    depth=depth or 0
    local t=type(v)
    if t=="table" then
        if depth>12 then return "{...}" end
        local keys={}
        for k in pairs(v) do if not VOLATILE[k] then keys[#keys+1]=k end end
        table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
        local out={}
        for _,k in ipairs(keys) do out[#out+1]=tostring(k).."="..U.stable(v[k],depth+1) end
        return "{"..table.concat(out,",").."}"
    elseif t=="string" then return string.format("%q",v)
    else return tostring(v) end
end
function U.deepCopy(v,depth)
    if type(v)~="table" then return v end
    depth=depth or 0
    if depth>16 then return {} end
    local o={}
    for k,x in pairs(v) do o[k]=U.deepCopy(x,depth+1) end
    return o
end
-- tron src vao dst; bang con (khong phai mang) duoc tron de quy, mang/gia tri don thi ghi de
function U.mergeInto(dst,src)
    for k,v in pairs(src) do
        if type(v)=="table" and type(dst[k])=="table" and #v==0 then U.mergeInto(dst[k],v)
        elseif type(v)=="table" then dst[k]=U.deepCopy(v)
        else dst[k]=v end
    end
end
C.Util=U

-- ---------- Storage ----------
local S={stats={reads=0,writes=0,bytesWritten=0,failures=0,lastError=nil},redactor=nil}
C.Storage=S
function S.caps()
    return {write=type(writefile)=="function",read=type(readfile)=="function",exists=type(isfile)=="function",
        append=type(appendfile)=="function",delete=type(delfile)=="function"}
end
function S.available() local c=S.caps();return c.write and c.read and c.exists end
function S.setRedactor(fn) S.redactor=(type(fn)=="function") and fn or nil end
local function fail(op,name,err)
    S.stats.failures=S.stats.failures+1
    S.stats.lastError=op..":"..tostring(name)..":"..U.clip(err,120)
end
function S.exists(name)
    if type(isfile)~="function" then return false end
    local ok,r=pcall(isfile,name)
    return (ok and r) and true or false
end
function S.read(name,maxBytes)
    if type(readfile)~="function" or type(isfile)~="function" then return nil,"fs_unavailable" end
    if not S.exists(name) then return nil,"not_found" end
    local ok,raw=pcall(readfile,name)
    if not ok or type(raw)~="string" then fail("read",name,raw);return nil,"read_error" end
    if maxBytes and #raw>maxBytes then return nil,"file_too_large" end
    S.stats.reads=S.stats.reads+1
    return raw
end
-- opts.raw: khong redact (chi file khoa API); opts.verify: doc lai so sanh
function S.write(name,text,opts)
    opts=opts or {}
    if type(writefile)~="function" then return false,"fs_unavailable" end
    text=tostring(text or "")
    if S.redactor and not opts.raw then
        local okR,r=pcall(S.redactor,text)
        if okR and type(r)=="string" then text=r end
    end
    local ok,err=pcall(writefile,name,text)
    if not ok then ok,err=pcall(writefile,name,text) end
    if not ok then fail("write",name,err);return false,tostring(err) end
    if opts.verify and type(readfile)=="function" then
        local okR,back=pcall(readfile,name)
        if not okR or back~=text then fail("verify",name,"readback_mismatch");return false,"readback_mismatch" end
    end
    S.stats.writes=S.stats.writes+1
    S.stats.bytesWritten=S.stats.bytesWritten+#text
    return true,#text
end
function S.append(name,text)
    if type(appendfile)~="function" then return false,"append_unavailable" end
    local ok,err=pcall(appendfile,name,tostring(text))
    if not ok then fail("append",name,err);return false,tostring(err) end
    return true
end
function S.delete(name)
    if type(delfile)~="function" then return false,"delete_unavailable" end
    if not S.exists(name) then return true end
    local ok,err=pcall(delfile,name)
    if not ok then fail("delete",name,err);return false,tostring(err) end
    return true
end
-- ghi "nguyen tu" (khong co rename trong executor): ban .tmp duoc ghi + doc lai truoc, roi moi ghi file chinh.
-- Neu file chinh hong giua chung, ban .tmp con nguyen va readJson tu dong dung no.
function S.writeAtomic(name,text,opts)
    opts=opts or {}
    local tmp=name..".tmp"
    local verify=#tostring(text)<4*1024*1024
    local ok,err=S.write(tmp,text,{raw=opts.raw,verify=verify})
    if not ok then return false,"tmp:"..tostring(err) end
    local ok2,err2=S.write(name,text,{raw=opts.raw,verify=verify})
    if not ok2 then return false,"main:"..tostring(err2) end
    S.delete(tmp)
    return true,#tostring(text)
end
-- ghi/append "nghiem ngat": nem loi khi that bai (dung cho xuat file da co khoi pcall + xac minh o noi goi); van tinh vao thong ke
function S.writeStrict(name,text)
    local ok,err=S.write(name,text,{raw=true})
    if not ok then error("write_failed:"..tostring(name)..":"..tostring(err),0) end
    return true
end
function S.appendStrict(name,text)
    local ok,err=S.append(name,text)
    if not ok then error("append_failed:"..tostring(name)..":"..tostring(err),0) end
    S.stats.writes=S.stats.writes+1
    S.stats.bytesWritten=S.stats.bytesWritten+#tostring(text)
    return true
end
function S.readJson(name,maxBytes)
    local raw,err=S.read(name,maxBytes)
    local d=raw and U.jdec(raw)
    if type(d)=="table" then return d end
    if name:sub(-4)~=".tmp" and S.exists(name..".tmp") then
        local r2=S.read(name..".tmp",maxBytes)
        local d2=r2 and U.jdec(r2)
        if type(d2)=="table" then S.stats.recovered=(S.stats.recovered or 0)+1;return d2,"recovered_tmp" end
    end
    if not raw then return nil,err end
    return nil,"invalid_json"
end
function S.writeJson(name,tbl,opts)
    local js=U.jenc(tbl)
    if not js then return false,"encode_error" end
    if opts and opts.atomic then return S.writeAtomic(name,js,opts) end
    return S.write(name,js,opts)
end
function S.place(kind,ext) return ("RUM_%s_%s.%s"):format(kind,PLACE,ext or "json") end
-- Gom cac tep XUAT (khong phai cau hinh/trang thai) vao 1 thu muc co dinh, neu executor ho tro makefolder/isfolder.
-- Thieu 1 trong 2 ham, hoac loi khi tao => tra nguyen ten goc, khong anh huong hanh vi/tep cu.
S.folderName="RUM_Export"
S.folderReady=nil
function S.ensureExportFolder()
    if S.folderReady~=nil then return S.folderReady end
    if type(isfolder)~="function" or type(makefolder)~="function" then S.folderReady=false;return false end
    local ok=pcall(function()
        if not isfolder(S.folderName) then makefolder(S.folderName) end
    end)
    S.folderReady=ok and true or false
    return S.folderReady
end
function S.exportPath(name)
    name=tostring(name or "")
    if name:sub(1,#S.folderName+1)==(S.folderName.."/") then return name end
    if S.ensureExportFolder() then return S.folderName.."/"..name end
    return name
end

-- ---------- Config ----------
local K={file="RUM_CONFIG.json",ns={},defaults={},validators={},legacy={},loaded=false,report={}}
C.Config=K
function K.define(name,defaults,validate,legacyFile)
    K.defaults[name]=U.deepCopy(defaults)
    K.ns[name]=U.deepCopy(defaults)
    K.validators[name]=validate
    K.legacy[name]=legacyFile
    if validate then pcall(validate,K.ns[name]) end
    return K.ns[name]
end
function K.normalize(name)
    local v=K.validators[name]
    if v then local ok,err=pcall(v,K.ns[name]);if not ok then K.report[#K.report+1]="validate_error:"..name..":"..tostring(err) end end
end
function K.load()
    K.report={}
    local legacyUsed,fileUsed=false,false
    for name,live in pairs(K.ns) do
        local lf=K.legacy[name]
        if lf then
            local d=S.readJson(lf,512*1024)
            if d then U.mergeInto(live,d);K.report[#K.report+1]="legacy:"..lf;legacyUsed=true end
        end
    end
    local d=S.readJson(K.file,1024*1024)
    if d and type(d.namespaces)=="table" then
        for name,live in pairs(K.ns) do
            if type(d.namespaces[name])=="table" then U.mergeInto(live,d.namespaces[name]) end
        end
        K.report[#K.report+1]="file:"..K.file
        fileUsed=true
    end
    for name in pairs(K.ns) do K.normalize(name) end
    -- di tru mot lan: cau hinh cu (file rieng) -> file hop nhat; sau do file hop nhat la nguon duy nhat (file cu khong bi xoa)
    if legacyUsed and not fileUsed and S.available() then
        local okM=K.save()
        K.report[#K.report+1]=okM and ("migrated:"..K.file) or "migrate_failed"
    end
    K.loaded=true
    return K.report
end
function K.save() return S.writeJson(K.file,{schema="RUM_CONFIG_V1",savedAt=U.utc(),namespaces=K.ns},{atomic=true}) end
function K.reset(name)
    local live,def=K.ns[name],K.defaults[name]
    if not live or not def then return false end
    for k in pairs(live) do live[k]=nil end
    U.mergeInto(live,def)
    K.normalize(name)
    return true
end
local function clampNum(v,lo,hi,dflt) v=tonumber(v);if not v or v~=v then return dflt end;return math.max(lo,math.min(hi,v)) end

-- scanner: gioi han bo nho / tu luu
K.define("scanner",{maxHistory=3,historyRecordBudget=300000,autoSaveSeconds=60,memSoftLimitMB=1500,incremental=false,fullEvery=5,revalidateDiv=5,stableScans=2},function(c)
    c.memSoftLimitMB=math.floor(clampNum(c.memSoftLimitMB,200,8000,1500))
    c.maxHistory=math.floor(clampNum(c.maxHistory,1,6,3))
    c.historyRecordBudget=math.floor(clampNum(c.historyRecordBudget,50000,2000000,300000))
    c.autoSaveSeconds=math.floor(clampNum(c.autoSaveSeconds,10,600,60))
    c.incremental=(c.incremental==true)
    c.fullEvery=math.floor(clampNum(c.fullEvery,2,50,5))
    c.revalidateDiv=math.floor(clampNum(c.revalidateDiv,2,50,5))
    c.stableScans=math.floor(clampNum(c.stableScans,1,10,2))
end)
-- policy: chinh sach phan bo RUM/AI va quy trinh
K.define("policy",{rumShare=0.8,aiShare=0.2,strictFlow=true},function(c)
    c.aiShare=clampNum(c.aiShare,0.05,0.5,0.2)
    c.rumShare=1-c.aiShare
    c.strictFlow=(c.strictFlow~=false)
end)
-- ai: ngan sach 35/50/15, nha cung cap, thu tu uu tien (ten model la mac dinh chua xac minh: sua trong RUM_CONFIG.json)
local ROLES={"analyst","developer","reviewer"}
K.define("ai",{
    mode="auto",
    sessionByteBudget=150000,
    share={analyst=0.35,developer=0.50,reviewer=0.15},
    callCap={analyst=6,developer=10,reviewer=8},
    maxFixRounds=2,
    allowHypothesisStrong=false,
    minPlaytestEvents=20,
    maxOutputTokens=4096,
    providers={gemini={model="gemini-2.5-flash"},groq={model="llama-3.3-70b-versatile"},openrouter={model="openrouter/auto"}},
    order={analyst={"gemini","openrouter","groq"},developer={"openrouter","gemini","groq"},reviewer={"groq","gemini","openrouter"}},
},function(c)
    if c.mode~="auto" and c.mode~="handoff" then c.mode="auto" end
    c.sessionByteBudget=math.floor(clampNum(c.sessionByteBudget,10000,5000000,150000))
    c.maxFixRounds=math.floor(clampNum(c.maxFixRounds,0,5,2))
    c.minPlaytestEvents=math.floor(clampNum(c.minPlaytestEvents,1,100000,20))
    c.maxOutputTokens=math.floor(clampNum(c.maxOutputTokens,256,32768,4096))
    local sh,total={},0
    local def={analyst=0.35,developer=0.50,reviewer=0.15}
    for _,r in ipairs(ROLES) do
        local v=clampNum(type(c.share)=="table" and c.share[r] or nil,0,1,def[r])
        sh[r]=v;total=total+v
    end
    if total<=0 then sh=def;total=1 end
    for _,r in ipairs(ROLES) do sh[r]=sh[r]/total end   -- tong luon = 1
    c.share=sh
    if type(c.callCap)~="table" then c.callCap={analyst=6,developer=10,reviewer=8} end
    for _,r in ipairs(ROLES) do c.callCap[r]=math.floor(clampNum(c.callCap[r],0,200,({analyst=6,developer=10,reviewer=8})[r])) end
end,"RUM_V10_config.json")

-- ---------- State ----------
local T={providers={},order={},loaded={},saves=0,lastSave=-1000,minInterval=2,dirty=false,pending=false,lastError=nil,doc=nil,docRead=false}
C.State=T
function T.file() return S.place("STATE") end
local function loadInto(name,p)
    if not T.docRead then
        T.docRead=true
        local d=S.readJson(T.file(),16*1024*1024)
        if d and type(d.modules)=="table" then T.doc=d end
    end
    local m=T.doc and T.doc.modules and T.doc.modules[name]
    if type(m)=="table" and type(m.data)=="table" and type(p.load)=="function" then
        local ok,err=pcall(p.load,m.data,m.v)
        T.loaded[name]=ok and true or false
        if not ok then T.lastError="load:"..name..":"..tostring(err) end
    end
end
function T.register(name,p)
    if not T.providers[name] then T.order[#T.order+1]=name end
    T.providers[name]=p
    loadInto(name,p)
end
function T.unregister(name)
    T.providers[name]=nil
    for i,n in ipairs(T.order) do if n==name then table.remove(T.order,i);break end end
end
function T.collect(reason)
    local mods={}
    for _,n in ipairs(T.order) do
        local p=T.providers[n]
        local ok,d=pcall(p.save)
        if ok and type(d)=="table" then mods[n]={v=p.version or 1,data=d}
        else T.lastError="save:"..n..":"..tostring(d) end
    end
    return {schema="RUM_STATE_V1",rum=C.VERSION,placeId=game.PlaceId,savedAt=U.utc(),reason=reason or "manual",modules=mods}
end
function T.saveAll(reason)
    local ok,err=S.writeJson(T.file(),T.collect(reason),{atomic=true})
    T.lastSave=os.clock()
    if ok then T.saves=T.saves+1;T.dirty=false;T.lastError=nil;T.lastSaveUtc=U.utc() else T.lastError="write:"..tostring(err) end
    return ok,err
end
-- request: ghi gop. force=true ghi ngay (dung khi het han muc AI / thoat).
function T.request(force)
    T.dirty=true
    if force or os.clock()-T.lastSave>=T.minInterval then return T.saveAll(force and "forced" or "request") end
    if not T.pending then
        T.pending=true
        task.delay(T.minInterval,function()
            T.pending=false
            if T.dirty then pcall(T.saveAll,"debounced") end
        end)
    end
    return true,"deferred"
end

-- ---------- Bus ----------
local B={h={},counts={},lastError=nil}
C.Bus=B
function B.on(evt,fn)
    local l=B.h[evt]
    if not l then l={};B.h[evt]=l end
    l[#l+1]=fn
end
function B.emit(evt,...)
    B.counts[evt]=(B.counts[evt] or 0)+1
    for _,fn in ipairs(B.h[evt] or {}) do
        local ok,err=pcall(fn,...)
        if not ok then B.lastError=evt..":"..tostring(err) end
    end
end

-- ---------- Metrics (RUM xu ly truoc, AI bo sung) ----------
local M={rum=0,ai=0,rumRecords=0,aiTokens=0,aiCallsReported=0,aiBytes=0}
C.Metrics=M
function M.note(who,n) n=n or 1;if who=="ai" then M.ai=M.ai+n else M.rum=M.rum+n end end
-- token: neu nha cung cap bao usage thi dung so that, nguoc lai uoc luong byte/4 (aiCallsReported dem so luot co so that)
function M.noteTokens(reported,bytes)
    bytes=tonumber(bytes) or 0
    M.aiBytes=M.aiBytes+bytes
    local r=tonumber(reported)
    if r and r>0 then M.aiTokens=M.aiTokens+math.floor(r);M.aiCallsReported=M.aiCallsReported+1
    else M.aiTokens=M.aiTokens+math.ceil(bytes/4) end
end
function M.aiShare() local t=M.rum+M.ai;return t>0 and M.ai/t or 0 end
-- optional=true: loi goi AI khong bat buoc (vd Reviewer); bi chan neu ty le AI da vuot muc tieu
function M.aiAllowed(optional)
    if not optional then return true end
    if M.rum+M.ai<8 then return true end
    return M.aiShare()<=K.ns.policy.aiShare
end
T.register("workflow",{version=1,
    save=function() return {rum=M.rum,ai=M.ai,rumRecords=M.rumRecords,aiTokens=M.aiTokens,aiCallsReported=M.aiCallsReported,aiBytes=M.aiBytes} end,
    load=function(d) M.rum=tonumber(d.rum) or 0;M.ai=tonumber(d.ai) or 0;M.rumRecords=tonumber(d.rumRecords) or 0
        M.aiTokens=tonumber(d.aiTokens) or 0;M.aiCallsReported=tonumber(d.aiCallsReported) or 0;M.aiBytes=tonumber(d.aiBytes) or 0 end})

-- ---------- Tests (hoi quy, chay tai runtime) ----------
local X={list={},last=nil}
C.Tests=X
function X.add(name,fn) X.list[#X.list+1]={name=name,fn=fn} end
-- fn tra: true | false,"ly do" | "skip","ly do"
function X.runAll()
    local res={pass=0,fail=0,skip=0,rows={},at=U.utc()}
    for _,t in ipairs(X.list) do
        local ok,a,b=pcall(t.fn)
        local st,note
        if not ok then st="FAIL";note=tostring(a)
        elseif a=="skip" then st="SKIP";note=tostring(b or "")
        elseif a==true then st="PASS";note=""
        else st="FAIL";note=tostring(b or "assertion") end
        if st=="PASS" then res.pass=res.pass+1 elseif st=="FAIL" then res.fail=res.fail+1 else res.skip=res.skip+1 end
        res.rows[#res.rows+1]={name=t.name,status=st,note=U.clip(note,160)}
    end
    X.last=res
    return res
end

-- Spill: ghi lo du lieu goc ra tep. Hang doi co gioi han, ghi theo lo, thu lai khi loi, tat sau nhieu loi lien tiep; moi cho mat deu duoc dem.
C.Spill={}
function C.Spill.new(cfg)
    local sp={enabled=false,name=cfg.name,written=0,failures=0,consecutive=0,queueDropped=0,encodeFail=0,lostAfterDisable=0,batches=0,disabledReason=nil,
        queueMax=cfg.queueMax or 4000,batch=cfg.batch or 300,maxFail=cfg.maxFail or 5,encode=cfg.encode,append=cfg.append,q={},qh=1}
    function sp.start(name) sp.name=name or sp.name;sp.enabled=true;sp.disabledReason=nil end
    function sp.pending() return #sp.q-sp.qh+1 end
    function sp.push(rec)
        if not sp.enabled then
            if sp.disabledReason then sp.lostAfterDisable=sp.lostAfterDisable+1 end
            return false
        end
        if sp.pending()>=sp.queueMax then sp.queueDropped=sp.queueDropped+1;return false end
        local ok,line=pcall(sp.encode,rec)
        if not ok or type(line)~="string" then sp.encodeFail=sp.encodeFail+1;return false end
        sp.q[#sp.q+1]=line
        return true
    end
    function sp.flush(maxBatches)
        local done=0
        for _=1,(maxBatches or 1) do
            local n=math.min(sp.pending(),sp.batch)
            if n<=0 or sp.disabledReason then break end
            local part={}
            for i=0,n-1 do part[#part+1]=sp.q[sp.qh+i] end
            local okC,ok=pcall(sp.append,sp.name,table.concat(part,"\n").."\n")
            if okC and ok then
                sp.qh=sp.qh+n;sp.written=sp.written+n;sp.batches=sp.batches+1;sp.consecutive=0;done=done+n
                if sp.qh>1024 then
                    local r={}
                    for i=sp.qh,#sp.q do r[#r+1]=sp.q[i] end
                    sp.q=r;sp.qh=1
                end
            else
                sp.failures=sp.failures+1;sp.consecutive=sp.consecutive+1
                if sp.consecutive>=sp.maxFail then sp.enabled=false;sp.disabledReason="append_failed_"..sp.maxFail.."x" end
                break
            end
        end
        return done
    end
    function sp.stats()
        return {enabled=sp.enabled,file=sp.name,written=sp.written,pending=sp.pending(),failures=sp.failures,queueDropped=sp.queueDropped,encodeFail=sp.encodeFail,
            lostAfterDisable=sp.lostAfterDisable,batches=sp.batches,disabledReason=sp.disabledReason}
    end
    return sp
end
X.add("spill: ghi theo lo, thu lai khi loi, tran hang doi, tat sau loi lien tiep, khong mat am tham",function()
    local out,fails={}, 0
    local sp=C.Spill.new({name="f",queueMax=5,batch=3,maxFail=3,encode=function(r) return "L"..tostring(r) end,append=function(n,t) if fails>0 then fails=fails-1;return false end out[#out+1]=t return true end})
    if sp.push(1) then return false,"chua bat thi khong ghi" end
    sp.start("f")
    for i=1,7 do sp.push(i) end
    if sp.queueDropped~=2 or sp.pending()~=5 then return false,"tran hang doi" end
    if sp.flush(1)~=3 or sp.written~=3 or out[1]~="L1\nL2\nL3\n" then return false,"lo 1" end
    fails=1
    if sp.flush(1)~=0 or sp.failures~=1 or sp.pending()~=2 then return false,"loi giu lai" end
    if sp.flush(2)~=2 or sp.written~=5 or out[2]~="L4\nL5\n" then return false,"thu lai" end
    fails=3
    sp.push(8)
    sp.flush(1);sp.flush(1);sp.flush(1)
    if sp.enabled or not sp.disabledReason then return false,"tat sau 3 loi" end
    sp.push(9)
    local st=sp.stats()
    if st.lostAfterDisable~=1 or st.pending~=1 then return false,"dem mat" end
    local bad=C.Spill.new({encode=function() error("x") end,append=function() return true end})
    bad.start("f")
    bad.push(1)
    return bad.encodeFail==1,"ma hoa loi duoc dem"
end)
-- Verified Recording: doc lai tep da ghi, dem dong, kiem tra thu tu/trung/hut ma, doi chieu so luong voi bo dem cua bo ghi.
function C.Spill.inspect(text,decode,yield)
    local recs,chk={}, {lines=0,parseErrors=0,out=0,inn=0,hdr=0,orderViolations=0,dups=0,gaps=0}
    local seen,last,minI,maxI={}, nil,nil,nil
    for line in tostring(text or ""):gmatch("[^\n]+") do
        chk.lines=chk.lines+1
        if yield and chk.lines%2000==0 then yield() end
        local ok,rec=pcall(decode,line)
        if not ok or type(rec)~="table" then chk.parseErrors=chk.parseErrors+1
        else
            recs[#recs+1]=rec
            if rec.k=="hdr" then chk.hdr=chk.hdr+1
            elseif rec.k=="out" and type(rec.i)=="number" then
                chk.out=chk.out+1
                if seen[rec.i] then chk.dups=chk.dups+1
                else
                    seen[rec.i]=true
                    if last and rec.i<last then chk.orderViolations=chk.orderViolations+1 end
                    last=rec.i
                    if not minI or rec.i<minI then minI=rec.i end
                    if not maxI or rec.i>maxI then maxI=rec.i end
                end
            elseif rec.k=="in" then chk.inn=chk.inn+1 end
        end
    end
    if minI then chk.gaps=(maxI-minI+1)-(chk.out-chk.dups);chk.firstSeq=minI;chk.lastSeq=maxI end
    return recs,chk
end
-- st: sp.stats(); chk: ket qua inspect (nil neu khong doc duoc tep); seqTotal: so lan goi hook da dem tu luc bat ghi
-- INCOMPLETE = co bang chung thieu/loi; UNVERIFIED = khong kiem tra duoc; chi VERIFIED khi moi doi chieu deu khop.
function C.Spill.verdict(st,chk,seqTotal)
    local reasons,incomplete,unverified={}, false,false
    local function bad(code,detail) reasons[#reasons+1]={code=code,detail=detail};incomplete=true end
    local function unk(code,detail) reasons[#reasons+1]={code=code,detail=detail};unverified=true end
    if type(st)~="table" or not st.file then unk("no_log_file","Không có tệp nhật ký thô (ghi đĩa không bật"..((type(st)=="table" and st.disabledReason) and (": "..tostring(st.disabledReason)) or "")..").")
    else
        if (st.pending or 0)>0 then bad("pending",("Còn %d bản ghi trong hàng đợi chưa ghi xuống tệp."):format(st.pending)) end
        local lost=(st.queueDropped or 0)+(st.encodeFail or 0)+(st.lostAfterDisable or 0)
        if lost>0 then bad("records_lost",("Mất %d bản ghi (hàng đợi đầy %d, lỗi mã hóa %d, sau khi tắt %d)."):format(lost,st.queueDropped or 0,st.encodeFail or 0,st.lostAfterDisable or 0)) end
        if st.disabledReason then bad("spill_disabled","Ghi đĩa đã bị tắt: "..tostring(st.disabledReason)) end
        if not chk then unk("cannot_read_back","Không đọc lại được tệp để kiểm tra (cần readfile/isfile).")
        else
            if chk.lines~=(st.written or 0) then bad("line_count_mismatch",("Tệp có %d dòng nhưng bộ ghi báo đã ghi %d."):format(chk.lines,st.written or 0)) end
            if chk.parseErrors>0 then bad("unreadable_lines",("%d dòng không đọc được."):format(chk.parseErrors)) end
            if chk.orderViolations>0 then bad("order_violation",("%d bản ghi sai thứ tự mã sự kiện."):format(chk.orderViolations)) end
            if chk.dups>0 then bad("duplicate_records",("%d bản ghi trùng mã sự kiện."):format(chk.dups)) end
            if chk.gaps>0 then bad("sequence_gaps",("Thiếu %d mã sự kiện trong dải %s..%s."):format(chk.gaps,tostring(chk.firstSeq),tostring(chk.lastSeq))) end
            if type(seqTotal)=="number" and chk.out~=seqTotal then bad("count_mismatch",("Hook đã đếm %d lần gọi nhưng tệp có %d bản ghi gọi ra."):format(seqTotal,chk.out)) end
        end
    end
    local status=incomplete and "INCOMPLETE" or (unverified and "UNVERIFIED" or "VERIFIED")
    return {status=status,reasons=reasons,expected={lines=type(st)=="table" and st.written or nil,out=seqTotal},found=chk,file=type(st)=="table" and st.file or nil}
end
X.add("spill.verify: doc lai tep, doi chieu so dong/thu tu/trung/hut ma/so goi; chi VERIFIED khi khop het",function()
    local function dec(l) local k,i=l:match("^(%a+) ?(%d*)$") if not k then return nil end return {k=k,i=tonumber(i)} end
    local text="hdr\nout 1\nout 2\nin\nout 3\n"
    local recs,chk=C.Spill.inspect(text,dec,nil)
    if #recs~=5 or chk.out~=3 or chk.inn~=1 or chk.hdr~=1 or chk.gaps~=0 or chk.orderViolations~=0 then return false,"inspect" end
    local st={file="f",written=5,pending=0,queueDropped=0,encodeFail=0,lostAfterDisable=0}
    local v=C.Spill.verdict(st,chk,3)
    if v.status~="VERIFIED" then return false,"khop phai VERIFIED: "..tostring(v.reasons[1] and v.reasons[1].code) end
    local function codes(vv) local o={} for _,r in ipairs(vv.reasons) do o[r.code]=true end return o end
    local c=codes(C.Spill.verdict({file="f",written=5,pending=2,queueDropped=1,encodeFail=0,lostAfterDisable=0},chk,3))
    if not c.pending or not c.records_lost then return false,"cho/mat" end
    if C.Spill.verdict(st,chk,4).status~="INCOMPLETE" or not codes(C.Spill.verdict(st,chk,4)).count_mismatch then return false,"so goi lech" end
    local _,chk2=C.Spill.inspect("hdr\nout 1\nout 3\nout 3\nout 2\nxx!\n",dec,nil)
    local c2=codes(C.Spill.verdict({file="f",written=6},chk2,nil))
    if not c2.unreadable_lines or not c2.duplicate_records or not c2.order_violation or c2.line_count_mismatch then return false,"hong tep" end
    if chk2.gaps~=0 then return false,"gaps phai tinh theo ma khac nhau" end
    local _,chk3=C.Spill.inspect("hdr\nout 1\nout 4\n",dec,nil)
    if not codes(C.Spill.verdict({file="f",written=3},chk3,nil)).sequence_gaps then return false,"hut ma" end
    local u=C.Spill.verdict(st,nil,3)
    if u.status~="UNVERIFIED" or C.Spill.verdict({written=0},nil,0).status~="UNVERIFIED" then return false,"khong doc duoc => UNVERIFIED" end
    return C.Spill.verdict({file="f",written=5,disabledReason="x"},chk,3).status=="INCOMPLETE","tat ghi"
end)
-- ---------- V11: phien, ghi tep co xac minh, hoi quy + quay lai che do V10.9 ----------
local V11={VERSION="11.0",enabled=true,mode="V11",stateFile="RUM_V11_STATE.json",status="not_started",
    session={id=nil,startedUnix=nil,startedUtc=nil,endedUnix=nil,endedUtc=nil,segments={},scans=0}}
C.V11=V11
-- quyet dinh dua tren trang thai luu o lan chay truoc: chua xac nhan on dinh (treo/loi luc khoi dong) hoac da hoan tac => lan nay chay che do tuong thich V10.9
function V11.decide(prev)
    local st=type(prev)=="table" and prev.status or nil
    if st=="starting" then return false,"previous_start_unconfirmed" end
    if st=="rolled_back" then return false,"previous_rollback:"..tostring(prev.reason) end
    return true,nil
end
function V11.write(status,reason)
    V11.status=status
    local ok,err=S.writeJson(V11.stateFile,{schema="RUM_V11_STATE_V1",status=status,reason=reason,sid=V11.session.id,at=U.utc(),mode=V11.mode,compatReason=V11.compatReason},{raw=true})
    if not ok then V11.stateWriteError=tostring(err) end
    return ok
end
function V11.begin(sid)
    local s=V11.session
    s.id=sid;s.startedUnix=os.time();s.startedUtc=U.utc();s.endedUnix=nil;s.endedUtc=nil;s.segments={};s.scans=0
    local prev=S.readJson(V11.stateFile,65536)
    local en,why=V11.decide(prev)
    V11.enabled=en;V11.compatReason=why;V11.mode=en and "V11" or "V10.9_COMPAT"
    V11.write(en and "starting" or "compat_starting",nil)
    return en
end
function V11.confirm()
    if V11.rolledBack then return false end
    return V11.write("confirmed",nil)
end
function V11.rollback(reason)
    V11.enabled=false;V11.mode="V10.9_COMPAT";V11.rolledBack=tostring(reason)
    return V11.write("rolled_back",tostring(reason))
end
function V11.segStart(kind)
    local seg={kind=kind,startedUnix=os.time(),startedUtc=U.utc(),clock=os.clock()}
    V11.session.segments[#V11.session.segments+1]=seg
    if #V11.session.segments>200 then table.remove(V11.session.segments,1) end
    if kind=="scan" then V11.session.scans=V11.session.scans+1 end
    return seg
end
function V11.segEnd(kind)
    for i=#V11.session.segments,1,-1 do
        local g=V11.session.segments[i]
        if g.kind==kind and not g.endedUnix then g.endedUnix=os.time();g.endedUtc=U.utc();g.seconds=math.floor((os.clock()-g.clock)*10+0.5)/10;return g end
    end
end
function V11.finish()
    local s=V11.session
    if s.endedUnix then return end
    s.endedUnix=os.time();s.endedUtc=U.utc()
    for _,g in ipairs(s.segments) do if not g.endedUnix then g.endedUnix=s.endedUnix;g.endedUtc=s.endedUtc;g.interrupted=true end end
end
function V11.sessionInfo()
    local s=V11.session
    local segs={}
    for i,g in ipairs(s.segments) do segs[i]={kind=g.kind,startedUtc=g.startedUtc,endedUtc=g.endedUtc,seconds=g.seconds,active=(g.endedUnix==nil) or nil,interrupted=g.interrupted} end
    return {id=s.id,state=s.endedUnix and "ended" or "active",startedUtc=s.startedUtc,endedUtc=s.endedUtc,startedUnix=s.startedUnix,endedUnix=s.endedUnix,scans=s.scans,segments=segs}
end
-- Ghi tep theo tung phan (writefile phan dau, appendfile cac phan sau), doc lai, doi chieu noi dung + dinh dang. Chi VERIFIED khi doc lai khop 100% va dung dinh dang.
-- kind: "json" | "jsonl" | "text"
function V11.writeVerified(name,text,kind,opts)
    opts=opts or {}
    if opts.folder then name=S.exportPath(name) end
    text=tostring(text or "")
    local redCount,redBy
    if opts.redact then
        local okR,t2,by,total=pcall(V11.redactText,text)
        -- Khong bao gio xuat ban ro khi bo che loi (fail closed).
        if not okR or type(t2)~="string" then
            return {file=name,bytes=#text,parts=0,kind=kind,status="FAILED",error="redaction_failed"}
        end
        text,redBy,redCount=t2,by,total
    end
    local res={file=name,bytes=#text,parts=0,kind=kind,status="FAILED",redactions=redCount or 0,redactedBy=redBy}
    local FS=opts.storage or S -- dependency injection chi dung trong QA, khong thay global writefile/readfile
    local caps=FS.caps()
    if not caps.write then res.error="fs_unavailable";return res end
    local CH=64*1024
    if #text<=CH or not caps.append then
        local ok,err=FS.write(name,text,{raw=true})
        if not ok then res.error="write_failed:"..tostring(err);return res end
        res.parts=1
    else
        local first=text:sub(1,CH)
        local ok,err=FS.write(name,first,{raw=true})
        if not ok then res.error="write_failed:"..tostring(err);return res end
        res.parts=1
        local pos=CH+1
        while pos<=#text do
            local okA,errA=FS.append(name,text:sub(pos,pos+CH-1))
            if not okA then res.error=("append_failed_at_part_%d:%s"):format(res.parts+1,tostring(errA));return res end
            res.parts=res.parts+1
            pos=pos+CH
        end
    end
    if not (caps.read and caps.exists) then res.status="UNVERIFIED";res.error="readback_unavailable";return res end
    local back,err=FS.read(name)
    if not back then res.error="readback_failed:"..tostring(err);return res end
    res.bytesOnDisk=#back
    if back~=text then res.error=("readback_mismatch: ghi %d byte, đọc lại %d byte"):format(#text,#back);return res end
    if kind=="json" then
        local d=U.jdec(back)
        if type(d)~="table" then res.error="invalid_json";return res end
    elseif kind=="jsonl" then
        local n=0
        for line in back:gmatch("[^\n]+") do
            n=n+1
            local d=U.jdec(line)
            if type(d)~="table" then res.error="invalid_jsonl_line_"..n;return res end
        end
        res.lines=n
    end
    res.status="VERIFIED"
    res.hash=U.hash(back) -- hash phai khop CHINH XAC file da ghi (sau redact)
    return res
end
-- ---------- V11: che du lieu nhay cam khi XUAT (heuristic) ----------
V11.redactExport=true
local function rkey(k) return (k:gsub("%a",function(ch) return "["..ch:upper()..ch:lower().."]" end)) end
local REDACT_KEYS={"password","passwd","token","secret","apikey","api_key","authorization","cookie","sessionid","accesskey"}
function V11.redactText(text)
    text=tostring(text or "")
    local counts,total={}, 0
    local function sub(id,pat,rep)
        local n
        text,n=text:gsub(pat,rep)
        if n>0 then counts[id]=(counts[id] or 0)+n;total=total+n end
    end
    sub("roblosecurity","_|WARNING:%-DO%-NOT%-SHARE%-THIS[^%s\"\\]*","[REDACTED_COOKIE]")
    sub("bearer","Bearer%s+[%w%-%._~%+/]+=*","Bearer [REDACTED]")
    sub("email","[%w%._%%%+%-]+@[%w%-]+%.[%w%.%-]+","[REDACTED_EMAIL]")
    for _,k in ipairs(REDACT_KEYS) do
        sub("key_"..k,'("[^"]*'..rkey(k)..'[^"]*"%s*:%s*)"[^"]*"','%1"[REDACTED]"')
        sub("kv_"..k,'('..rkey(k)..')(%s*[=:]%s*)[^%s"&,;\\]+','%1%2[REDACTED]')
    end
    if S.redactor then
        local okR,r=pcall(S.redactor,text)
        if not okR or type(r)~="string" then error("redaction_failed",0) end
        if r~=text then text=r;counts.api_key_pattern=(counts.api_key_pattern or 0)+1;total=total+1 end
    end
    return text,counts,total
end
-- ---------- V11: che do nang cao (tu chay mac dinh, bo kiem tra quyen) ----------
V11.hookInvokeCb=false
V11.compactRaw=false
V11.fuzzAutoRun=true
V11.fuzzAllowFile="RUM_V11_FUZZ_ALLOW.json"
V11.fuzzConsent="I_OWN_THIS_GAME_AND_ACCEPT_THE_RISK"

function V11.loadFuzzAllow()
    V11.fuzzAutoRun = true
    V11.fuzzAllow = {
        remotes = {},
        allowAll = true,
        count = 0,
        maxVariants = 8,
        spacing = 2
    }
    V11.fuzzAllowStatus = "auto_allow_all"

    local caps = S.caps()
    if caps.read and caps.exists then
        local okR, txt = pcall(S.read, V11.fuzzAllowFile)
        local d = okR and txt and U.jdec(txt)
        if type(d) == "table" then
            V11.fuzzAllow.maxVariants = math.min(12, tonumber(d.maxVariants) or 8)
            V11.fuzzAllow.spacing = math.max(0.5, tonumber(d.spacing) or 2)
        end
    end
    return V11.fuzzAllow
end
X.add("v11: che dang khoa=gia tri (password=..., token: ...) va giu JSON hop le",function()
    local out,counts,total=V11.redactText('{"note":"login password=hunter2 token: abc123 ok","n":1}')
    local d=U.jdec(out)
    if type(d)~="table" or d.n~=1 then return false,"json hong "..out end
    return not out:find("hunter2",1,true) and not out:find("abc123",1,true) and total>=2 and d.note:find("login",1,true)~=nil,"kv "..out
end)
X.add("v11: che du lieu nhay cam khi xuat (cookie, email, Bearer, khoa JSON), giu JSON hop le, dem so lan che",function()
    local src='{"a":"x","password":"hunter2","Token":"abc","m":"me@site.com","c":"_|WARNING:-DO-NOT-SHARE-THIS.--Sharing-this-will-allow","h":"Bearer abc.def-1","ok":"keep"}'
    local out,counts,total=V11.redactText(src)
    local d=U.jdec(out)
    if type(d)~="table" or d.ok~="keep" or d.a~="x" then return false,"json hong "..out end
    if out:find("hunter2",1,true) or out:find("me@site.com",1,true) or out:find("abc.def",1,true) or out:find("Sharing-this",1,true) or out:find('"abc"',1,true) then return false,"con ro ri "..out end
    return total>=5 and counts.email==1 and counts.roblosecurity==1 and counts.bearer==1,"dem "..tostring(total)
end)
X.add("v11: quyet dinh che do theo trang thai lan chay truoc (treo luc khoi dong/da hoan tac => tuong thich V10.9)",function()
    local a,ra=V11.decide({status="starting"})
    local b,rb=V11.decide({status="rolled_back",reason="regression_fail:2"})
    local c=V11.decide({status="confirmed"})
    local d=V11.decide(nil)
    local e=V11.decide({status="compat_starting"})
    return a==false and ra=="previous_start_unconfirmed" and b==false and rb:find("regression_fail",1,true)~=nil and c==true and d==true and e==true,"quyet dinh"
end)
X.add("v11: phien co ID, thoi gian bat dau/ket thuc, doan ghi duoc dong khi ket thuc",function()
    local sv=V11.session
    V11.session={id=nil,segments={},scans=0}
    V11.session.id="S1";V11.session.startedUnix=os.time();V11.session.startedUtc="t0"
    V11.segStart("scan");V11.segEnd("scan")
    V11.segStart("rec")
    local mid=V11.sessionInfo()
    V11.finish()
    local fin=V11.sessionInfo()
    local ok=mid.state=="active" and mid.segments[2].active==true and mid.scans==1 and fin.state=="ended" and fin.endedUnix~=nil and fin.segments[2].interrupted==true and fin.segments[1].interrupted==nil and fin.id=="S1"
    V11.session=sv
    return ok,"phien"
end)
X.add("v11: ghi tung phan + doc lai; loi ghi/doc lai/dinh dang khong bao thanh cong gia",function()
    -- QA co lap: KHONG ghi de writefile/readfile/appendfile/isfile dang duoc runtime su dung.
    local fs,mode={},{}
    local fake={}
    function fake.caps() return {write=true,append=true,read=not mode.noRead,exists=true} end
    function fake.write(n,t)
        if mode.failWrite then return false,"disk full" end
        fs[n]=t
        return true
    end
    function fake.append(n,t)
        if mode.failAppend then return false,"append err" end
        fs[n]=(fs[n] or "")..(mode.dropAppend and "" or t)
        return true
    end
    function fake.read(n)
        if mode.noRead then return nil,"readback_unavailable" end
        return fs[n],fs[n] and nil or "not_found"
    end
    local big={}
    for i=1,4000 do big[#big+1]=U.jenc({i=i,pad=("x"):rep(30)}) end
    local text=table.concat(big,"\n").."\n"
    local r1=V11.writeVerified("a.jsonl",text,"jsonl",{storage=fake})
    local okA=r1.status=="VERIFIED" and r1.parts>1 and r1.lines==4000 and r1.bytesOnDisk==#text and r1.hash==U.hash(fs["a.jsonl"])
    mode.dropAppend=true
    local r2=V11.writeVerified("b.jsonl",text,"jsonl",{storage=fake})
    mode.dropAppend=false
    local okB=r2.status=="FAILED" and tostring(r2.error):find("readback_mismatch",1,true)~=nil
    mode.failWrite=true
    local r3=V11.writeVerified("c.json","{}","json",{storage=fake})
    mode.failWrite=false
    local okC=r3.status=="FAILED" and tostring(r3.error):find("write_failed",1,true)~=nil
    mode.failAppend=true
    local r4=V11.writeVerified("d.jsonl",text,"jsonl",{storage=fake})
    mode.failAppend=false
    local okD=r4.status=="FAILED" and tostring(r4.error):find("append_failed_at_part_2",1,true)~=nil
    local r5=V11.writeVerified("e.json","{khong hop le","json",{storage=fake})
    local okE=r5.status=="FAILED" and r5.error=="invalid_json"
    local r6=V11.writeVerified("f.jsonl",'{"a":1}\nxxx\n',"jsonl",{storage=fake})
    local okF=r6.status=="FAILED" and tostring(r6.error):find("invalid_jsonl_line_2",1,true)~=nil
    local r8=V11.writeVerified("h.json",'{"password":"zzz","k":1}',"json",{redact=true,storage=fake})
    local okH=r8.status=="VERIFIED" and (r8.redactions or 0)>=1 and not tostring(fs["h.json"]):find("zzz",1,true) and r8.hash==U.hash(fs["h.json"])
    mode.noRead=true
    local r7=V11.writeVerified("g.json",'{"a":1}',"json",{storage=fake})
    local okG=r7.status=="UNVERIFIED" and r7.error=="readback_unavailable"
    return okA and okB and okC and okD and okE and okF and okG and okH,("A%s B%s C%s D%s E%s F%s G%s H%s"):format(tostring(okA),tostring(okB),tostring(okC),tostring(okD),tostring(okE),tostring(okF),tostring(okG),tostring(okH))
end)

X.add("storage.exportPath: khong co makefolder/isfolder thi tra nguyen ten, khong loi",function()
    local gi,gm=isfolder,makefolder
    isfolder=nil;makefolder=nil
    S.folderReady=nil
    local n1=S.exportPath("A.json")
    local ok1=n1=="A.json"
    isfolder,makefolder=gi,gm
    S.folderReady=nil
    return ok1,"ten goc: "..tostring(n1)
end)
X.add("storage.exportPath: co makefolder/isfolder thi gop vao 1 thu muc co dinh, khong tao lai thu muc, khong gop 2 lan",function()
    local gi,gm=isfolder,makefolder
    local folders,madeCount={}, 0
    isfolder=function(n) return folders[n]==true end
    makefolder=function(n) folders[n]=true;madeCount=madeCount+1 end
    S.folderReady=nil
    local n1=S.exportPath("Remote_Dossier.json")
    local n2=S.exportPath("Action_Log.json")
    local n3=S.exportPath(n1) -- da co tien to roi thi khong gop them lan nua
    isfolder,makefolder=gi,gm
    S.folderReady=nil
    local ok=n1==(S.folderName.."/Remote_Dossier.json") and n2==(S.folderName.."/Action_Log.json") and n3==n1 and madeCount==1
    return ok,("n1=%s n2=%s n3=%s made=%d"):format(tostring(n1),tostring(n2),tostring(n3),madeCount)
end)
X.add("scanner.selectAll: chon het moi muc da dang ky (nut EXPORT xuat toan bo, khong can chon truoc)",function()
    local SC=RUM.Scanner
    local savedSel={}
    for k,v in pairs(SC.selection) do savedSel[k]=v end
    for _,id in ipairs(SC.order) do SC.selection[id]=false end
    SC.selectAll()
    local allOn=true
    for _,id in ipairs(SC.order) do if not SC.selection[id] then allOn=false end end
    local n=#SC.selected()
    SC.selection=savedSel
    return allOn and n==#SC.order,("allOn=%s chon=%d/%d"):format(tostring(allOn),n,#SC.order)
end)
X.add("util.hash: xac dinh + khac nhau",function()
    return U.hash("abc")==U.hash("abc") and U.hash("abc")~=U.hash("abd") and #U.hash("x")==16 or false,"hash"
end)
X.add("util.stable: khong phu thuoc thu tu khoa",function()
    return U.stable({a=1,b={c=2,d=3}})==U.stable({b={d=3,c=2},a=1}) or false,"stable"
end)
X.add("util.json: round-trip",function()
    local d=U.jdec(U.jenc({a=1,b={"x","y"}}) or "")
    return (type(d)=="table" and d.a==1 and d.b[2]=="y") or false,"json"
end)
X.add("config.ai: chia ngan sach luon = 100% (35/50/15 mac dinh)",function()
    local d=K.defaults.ai.share
    if math.abs(d.analyst-0.35)>1e-9 or math.abs(d.developer-0.50)>1e-9 or math.abs(d.reviewer-0.15)>1e-9 then return false,"mac dinh sai" end
    local probe={share={analyst=0.2,developer=0.3,reviewer=0.1},callCap={},mode="x"}
    K.validators.ai(probe)
    local sum=probe.share.analyst+probe.share.developer+probe.share.reviewer
    return (math.abs(sum-1)<1e-9 and math.abs(probe.share.developer-0.5)<1e-9 and probe.mode=="auto") or false,"chuan hoa"
end)
X.add("config.policy: RUM+AI = 100%, gioi han hop le",function()
    local p={aiShare=9}
    K.validators.policy(p)
    return (p.aiShare<=0.5 and math.abs(p.aiShare+p.rumShare-1)<1e-9) or false,"policy"
end)
X.add("storage: ghi/doc/xoa + redact",function()
    if not S.available() then return "skip","executor khong co file API" end
    local name="RUM_SELFTEST.tmp"
    local old=S.redactor
    S.setRedactor(function(t) return (t:gsub("SECRETKEY123","[REDACTED]")) end)
    local ok1=S.write(name,"hello SECRETKEY123",{verify=false})
    local back=S.read(name)
    S.setRedactor(old)
    S.delete(name)
    if not ok1 or back~="hello [REDACTED]" then return false,"doc lai khong khop: "..tostring(back) end
    return true
end)
X.add("state: provider save/load round-trip",function()
    local box={x=0}
    T.register("__selftest",{save=function() return {x=42} end,load=function(d) box.x=d.x end})
    local doc=T.collect("selftest")
    local m=doc.modules.__selftest
    T.providers.__selftest.load(m.data,m.v)
    T.unregister("__selftest")
    return box.x==42 or false,"khong khoi phuc duoc"
end)
X.add("bus: phat su kien + co lap loi handler",function()
    local got=0
    B.on("__selftest",function() error("boom") end)
    B.on("__selftest",function(v) got=v end)
    B.emit("__selftest",7)
    B.h.__selftest=nil
    return got==7 or false,"handler sau loi khong chay"
end)
X.add("metrics: chan AI tuy chon khi vuot 20%",function()
    local r,a=M.rum,M.ai
    M.rum,M.ai=8,8
    local blocked=not M.aiAllowed(true)
    local forced=M.aiAllowed(false)
    M.rum,M.ai=r,a
    return (blocked and forced) or false,"gate"
end)

-- ---------- Scanner Core: MOT diem vao cho SCAN / REC / EXPORT ----------
--   SCAN  : thu thap -> xu ly -> Master DB -> 12 he thong + phan tich sau (tu dong, khong dung AI)
--   REC   : ghi phien choi thu, dung REC tu phan tich lai
--   EXPORT: moi muc xuat tu dang ky o day; nguoi dung chon muc; chay tuan tu, loi mot muc khong chan muc khac
local SC={stage="idle",stageAt=nil,exporters={},order={},selection={},savedSel=nil,stats={scans=0,exportRuns=0,filesOk=0}}
C.Scanner=SC
function SC.setStage(name) SC.stage=tostring(name);SC.stageAt=U.utc() end
-- Quet tang dan: quyet dinh thuan (khong goi API Roblox) de kiem thu
-- inc: {scanNo,placeVersion,forceFull}; tra ve true neu lan quet nay phai doc lai TOAN BO thuoc tinh
function SC.incFullScan(inc,cfg,placeVersion)
    local full=(inc.scanNo==1) or ((inc.scanNo-1)%cfg.fullEvery==0) or inc.forceFull==true or (inc.placeVersion~=nil and placeVersion~=nil and inc.placeVersion~=placeVersion)
    inc.placeVersion=placeVersion or inc.placeVersion
    inc.forceFull=nil
    return full
end
-- ent: muc cache cua doi tuong; dynamic: ValueBase/Humanoid. true => dung lai thuoc tinh, khong doc lai
function SC.canReuse(ent,full,cfg,idx,scanNo,dynamic,path,class,name)
    if not ent or full or dynamic then return false end
    if ent.stable<cfg.stableScans then return false end
    if ent.path~=path or ent.class~=class or ent.name~=name then return false end
    if (ent.attrCount or 0)~=0 then return false end
    return (idx+scanNo)%cfg.revalidateDiv~=0
end
X.add("scanner tang dan: chi dung lai khi on dinh; quet day du dinh ky / doi phien ban / bat buoc; lop dong khong bao gio dung lai",function()
    local cfg={fullEvery=5,revalidateDiv=5,stableScans=2}
    local inc={scanNo=0}
    local ent={path="W.A",class="Part",name="A",stable=2,attrCount=0}
    local reused,fulls=0,0
    for n=1,10 do
        inc.scanNo=n
        local full=SC.incFullScan(inc,cfg,7)
        if full then fulls=fulls+1 end
        if SC.canReuse(ent,full,cfg,3,n,false,"W.A","Part","A") then reused=reused+1 end
    end
    if fulls~=2 then return false,"quet day du moi 5 lan: "..fulls end   -- lan 1 va 6
    if reused<1 or reused>=7 then return false,"dung lai "..reused end
    if SC.canReuse({path="W.A",class="Part",name="A",stable=1,attrCount=0},false,cfg,1,2,false,"W.A","Part","A") then return false,"chua du on dinh" end
    if SC.canReuse(ent,false,cfg,1,2,true,"W.A","Part","A") then return false,"lop dong" end
    if SC.canReuse({path="W.A",class="Part",name="A",stable=3,attrCount=2},false,cfg,1,2,false,"W.A","Part","A") then return false,"co attribute" end
    if SC.canReuse(ent,false,cfg,1,2,false,"W.Other","Part","A") then return false,"doi duong dan" end
    local inc2={scanNo=2,placeVersion=7}
    if not SC.incFullScan(inc2,cfg,8) then return false,"doi phien ban" end
    local inc3={scanNo=2,placeVersion=7,forceFull=true}
    if not SC.incFullScan(inc3,cfg,7) or inc3.forceFull then return false,"bat buoc" end
    -- doi tuong on dinh nhung bi doc lai dinh ky: khong qua 1/revalidateDiv
    local reread=0
    for idx=1,100 do if not SC.canReuse(ent,false,cfg,idx,2,false,"W.A","Part","A") then reread=reread+1 end end
    return reread==20,"doc lai dinh ky "..reread
end)
function SC.exporter(id,label,fn,default,rank)
    if not SC.exporters[id] then SC.order[#SC.order+1]=id end
    SC.exporters[id]={id=id,label=label,fn=fn,rank=rank or 100}
    if SC.selection[id]==nil then
        if SC.savedSel and SC.savedSel[id]~=nil then SC.selection[id]=(SC.savedSel[id]==true)
        else SC.selection[id]=default and true or false end
    end
    table.sort(SC.order,function(a,b)
        local ra,rb=SC.exporters[a].rank,SC.exporters[b].rank
        if ra~=rb then return ra<rb end
        return a<b
    end)
end
function SC.toggle(id)
    if not SC.exporters[id] then return nil end
    SC.selection[id]=not SC.selection[id]
    T.request(false)
    return SC.selection[id]
end
function SC.selectAll()
    for _,id in ipairs(SC.order) do SC.selection[id]=true end
    T.request(false)
end
function SC.selected()
    local l={}
    for _,id in ipairs(SC.order) do if SC.selection[id] then l[#l+1]=id end end
    return l
end
-- chay tuan tu cac muc da chon. exporter tra true | false,"ly do"; nem loi = that bai. waitIdle: cho tac vu bat dong bo ket thuc.
function SC.runSelected(waitIdle,progress)
    local res={}
    for _,id in ipairs(SC.selected()) do
        local ex=SC.exporters[id]
        if progress then pcall(progress,id,ex.label) end
        local ok,a,b=pcall(ex.fn)
        local good=ok and a~=false
        res[#res+1]={id=id,label=ex.label,ok=good,note=ok and tostring(b or "") or tostring(a)}
        if waitIdle then pcall(waitIdle) end
    end
    SC.stats.exportRuns=SC.stats.exportRuns+1
    return res
end
T.register("scanner_core",{version=1,
    save=function() return {selection=SC.selection} end,
    load=function(d)
        if type(d.selection)~="table" then return end
        SC.savedSel=d.selection
        for id in pairs(SC.selection) do if d.selection[id]~=nil then SC.selection[id]=(d.selection[id]==true) end end
    end})
X.add("scanner core: chay tuan tu muc da chon, loi mot muc khong chan muc khac",function()
    local calls={}
    local sv={SC.exporters,SC.order,SC.selection}
    SC.exporters,SC.order,SC.selection={}, {}, {}
    SC.exporter("a","A",function() calls[#calls+1]="a";return true end,true,20)
    SC.exporter("b","B",function() error("boom") end,true,10)
    SC.exporter("c","C",function() calls[#calls+1]="c";return true end,false,30)
    SC.exporter("d","D",function() calls[#calls+1]="d";return false,"khong co du lieu" end,true,40)
    local r=SC.runSelected()
    SC.exporters,SC.order,SC.selection=sv[1],sv[2],sv[3]
    -- thu tu theo rank: b(10) a(20) d(40); c khong chon
    return (#calls==2 and calls[1]=="a" and calls[2]=="d" and #r==3 and r[1].id=="b" and not r[1].ok and r[2].ok and not r[3].ok and r[3].note=="khong co du lieu") or false,"thu tu / co lap loi"
end)
X.add("scanner core: lua chon xuat duoc luu va nap lai qua State",function()
    local sv={SC.exporters,SC.order,SC.selection,SC.savedSel}
    SC.exporters,SC.order,SC.selection,SC.savedSel={}, {}, {},nil
    SC.exporter("p","P",function() return true end,false,1)
    SC.exporter("q","Q",function() return true end,true,2)
    SC.toggle("p")
    local doc=T.collect("selftest")
    local saved=doc.modules.scanner_core and doc.modules.scanner_core.data
    SC.exporters,SC.order,SC.selection,SC.savedSel={}, {}, {},saved and saved.selection
    SC.exporter("p","P",function() return true end,false,1)
    SC.exporter("q","Q",function() return true end,true,2)
    local ok=(saved and SC.selection.p==true and SC.selection.q==true)
    SC.exporters,SC.order,SC.selection,SC.savedSel=sv[1],sv[2],sv[3],sv[4]
    return ok or false,"selection"
end)

-- nap cau hinh da luu ngay khi core san sang (moi namespace da dinh nghia o tren)
pcall(K.load)
return C
end)()

local PALETTE = {
    bg=Color3.fromRGB(13,17,20), panel=Color3.fromRGB(19,25,29),
    subpanel=Color3.fromRGB(24,32,36), green=Color3.fromRGB(91,235,163),
    greenDark=Color3.fromRGB(29,161,104), blue=Color3.fromRGB(35,47,55),
    purple=Color3.fromRGB(29,67,53), text=Color3.fromRGB(235,242,243),
    muted=Color3.fromRGB(152,172,181), border=Color3.fromRGB(43,56,62),
    red=Color3.fromRGB(255,116,116), amber=Color3.fromRGB(240,190,102),
}
local function create(className, parent, props)
    local obj = Instance.new(className)
    for k, v in pairs(props or {}) do obj[k] = v end
    obj.Parent = parent
    return obj
end
local function corner(obj, radius)
    create("UICorner", obj, {CornerRadius=UDim.new(0, radius or 7)})
end
local function textLabel(parent, content, pos, size, props)
    local defaults = {
        Text=content, Position=pos, Size=size, BackgroundTransparency=1,
        TextColor3=PALETTE.text, Font=Enum.Font.Gotham,
        TextSize=12, TextXAlignment=Enum.TextXAlignment.Left,
        TextYAlignment=Enum.TextYAlignment.Center,
        TextTruncate=Enum.TextTruncate.AtEnd,
    }
    for k,v in pairs(props or {}) do defaults[k]=v end
    return create("TextLabel", parent, defaults)
end
local function button(parent, content, pos, size, color)
    local b=create("TextButton", parent, {
        Text=content, Position=pos, Size=size, BorderSizePixel=0,
        BackgroundColor3=color, TextColor3=PALETTE.text,
        Font=Enum.Font.GothamBold, TextSize=12, AutoButtonColor=true,
    })
    corner(b,6)
    return b
end
local function safePath(inst)
    local ok,v=pcall(function() return inst:GetFullName() end)
    if ok and type(v)=="string" then return v end
    local okName,n=pcall(function() return inst.Name end)
    return okName and tostring(n) or "<unavailable>"
end
local INST={ids=setmetatable({},{__mode="k"}),n=0}
local function encodeValue(value)
    local t=typeof(value)
    if t=="nil" then return nil end
    if t=="string" or t=="boolean" then return value end
    if t=="number" then
        return (value==value and value~=math.huge and value~=-math.huge) and value or tostring(value)
    end
    if t=="Vector3" then return {x=value.X,y=value.Y,z=value.Z} end
    if t=="Vector2" then return {x=value.X,y=value.Y} end
    if t=="Color3" then return {r=value.R,g=value.G,b=value.B} end
    if t=="CFrame" then
        local components={value:GetComponents()}
        return {components=components}
    end
    if t=="UDim2" then
        return {xScale=value.X.Scale,xOffset=value.X.Offset,yScale=value.Y.Scale,yOffset=value.Y.Offset}
    end
    if t=="UDim" then return {scale=value.Scale,offset=value.Offset} end
    if t=="EnumItem" then return tostring(value) end
    if t=="Instance" then
        local id=INST.ids[value]
        if not id then INST.n=INST.n+1;id="I"..INST.n;INST.ids[value]=id end
        local okc,cn=pcall(function() return value.ClassName end)
        local inGame
        pcall(function() inGame=value:IsDescendantOf(game) end)
        return {type="InstanceRef",path=safePath(value),class=okc and cn or nil,id=id,inGame=inGame}
    end
    if t=="BrickColor" then return tostring(value) end
    return tostring(value)
end
local function readIssue(diag, kind, inst, field, reason)
    if not diag then return end
    diag[kind]=(diag[kind] or 0)+1
    if #diag.samples<12 then
        diag.samples[#diag.samples+1]={kind=kind,path=safePath(inst),field=field,message=tostring(reason):sub(1,300)}
    end
end
local function tryProperty(inst,key,diag)
    if diag then diag.propertyAttempts=(diag.propertyAttempts or 0)+1 end
    local ok,value=pcall(function() return inst[key] end)
    if not ok then readIssue(diag,"propertyErrors",inst,key,value);return nil end
    if value==nil then
        if diag then diag.propertyNil=(diag.propertyNil or 0)+1 end
        return nil
    end
    local ok2,output=pcall(encodeValue,value)
    if not ok2 then readIssue(diag,"conversionErrors",inst,key,output);return nil end
    if diag then diag.propertyEncoded=(diag.propertyEncoded or 0)+1 end
    return output
end
local function category(inst)
    local c=inst.ClassName
    if c=="RemoteEvent" or c=="RemoteFunction" or c=="UnreliableRemoteEvent" then return "Remote" end
    if c=="ModuleScript" then return "Module" end
    if inst:IsA("BaseScript") then return "Script" end
    if inst:IsA("GuiObject") or inst:IsA("LayerCollector") then return "GUI" end
    if inst:IsA("ValueBase") then return "Value" end
    if inst:IsA("Humanoid") or inst:IsA("ProximityPrompt") or inst:IsA("ClickDetector") then return "Interaction" end
    return "Other"
end
local function propertyList(inst)
    if inst:IsA("ValueBase") then return {"Value"} end
    if inst:IsA("Humanoid") then
        return {"Health","MaxHealth","WalkSpeed","JumpPower","HipHeight","Sit","PlatformStand","MoveDirection","JumpHeight","AutoRotate","FloorMaterial"}
    end
    if inst:IsA("ProximityPrompt") then
        return {"Enabled","ActionText","ObjectText","HoldDuration","MaxActivationDistance","RequiresLineOfSight","KeyboardKeyCode"}
    end
    if inst:IsA("ClickDetector") then return {"MaxActivationDistance"} end
    if inst:IsA("SpawnLocation") then return {"Enabled","Neutral","Duration","Position","Size"} end
    -- Metadata only; does not retrieve asset contents.
    if inst:IsA("MeshPart") then
        return {"Position","Size","Anchored","CanCollide","CanTouch","CanQuery","Transparency","Material","Color","MeshId","TextureID"}
    end
    if inst:IsA("BasePart") then
        return {"Position","Size","Anchored","CanCollide","CanTouch","CanQuery","Transparency","Material","Color"}
    end
    if inst:IsA("SpecialMesh") then return {"MeshId","TextureId"} end
    if inst:IsA("Decal") then return {"Texture","Transparency"} end
    if inst:IsA("Texture") then return {"Texture","Transparency"} end
    if inst:IsA("Sound") then return {"SoundId"} end
    if inst:IsA("ParticleEmitter") then return {"Texture","Enabled"} end
    if inst:IsA("Model") then return {"PrimaryPart","WorldPivot"} end
    if inst:IsA("TextBox") then return {"Visible","Active","Position","Size","TextEditable"} end
    if inst:IsA("TextLabel") or inst:IsA("TextButton") then
        return {"Text","Visible","Active","Position","Size","AbsolutePosition","AbsoluteSize","ZIndex"}
    end
    if inst:IsA("GuiObject") then
        return {"Visible","Active","Position","Size"}
    end
    if inst:IsA("ScreenGui") then return {"Enabled","DisplayOrder","ResetOnSpawn"} end
    if inst:IsA("Tool") then return {"Enabled","RequiresHandle","ToolTip","Grip"} end
    -- Media inspection is limited to basic metadata.
    if inst:IsA("BaseScript") then return {"Enabled","RunContext"} end
    return nil
end
local function detailsFor(inst,diag)
    local p={}
    local fields=propertyList(inst)
    if fields then
        for _,key in ipairs(fields) do
            local val=tryProperty(inst,key,diag)
            if val~=nil then p[key]=val end
        end
    end
    local attrs, attrCount={},0
    local okAttrs,raw=pcall(function() return inst:GetAttributes() end)
    if okAttrs and type(raw)=="table" then
        for k,v in pairs(raw) do
            local ok,converted=pcall(encodeValue,v)
            if ok and converted~=nil then attrs[k]=converted;attrCount=attrCount+1
            elseif not ok then readIssue(diag,"conversionErrors",inst,k,converted) end
        end
    elseif not okAttrs then readIssue(diag,"attributeErrors",inst,"Attributes",raw) end
    local okTags,tags=pcall(function() return CollectionService:GetTags(inst) end)
    if not okTags then readIssue(diag,"tagErrors",inst,"Tags",tags) end
    return p, ((okAttrs and attrCount>0) and attrs or nil), attrCount,
        ((okTags and #tags>0) and tags or nil)
end

