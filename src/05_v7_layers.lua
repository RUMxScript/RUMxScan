-- =====================================================================
-- V7 LAYERS (them vao RUM V6.1): Source & Logic / Communication / Server link /
-- Remote Inventory / Coverage 7 lop.
-- THU DONG: chi quan sat nhung gi game tu thuc hien. Khong gui lai, khong tu goi,
-- khong sua Remote. Server logic KHONG doc duoc tu client: lop 7 chi la SUY LUAN.
-- =====================================================================
local V7=(function()
local M={}
M.sourceMode="full"      -- "full" | "summary"
M.MAX_SCRIPTS=450
M.INCREMENTAL_SOURCE=true
M.MAX_PER=30000
M.MAX_TOTAL=2500000
M.TIME_BUDGET=100
M.TIMEOUT=5
M.sessionId=("S%d-%04d"):format(os.time(),math.random(0,9999))
M.comm={scanId=M.sessionId.."-001",rawCalls={},rawDropped=0,rawSeq=0,unobserved=0,rawIncoming={},rawInDropped=0,lastOut=nil,series={},seriesDropped=0,events={},remotes={},dropped=0,hook="not_started",startedAt=os.clock(),obs={},pendingObs=0,notices={},active=true}
local comm=M.comm
-- Remote Logger tich hop: log theo SESSION (khong reset moi lan quet), cung ten co so voi file Master.
M.modlog={calls={},dropped=0,seq=0,noisySkipped=0,status="not_started",hooked={},restore={},startedAt=os.clock(),liveReady=false,
    liveFile=RUM.Storage.exportPath(("RUM_MASTER_%s_%s_10_REMOTE_LIVE.txt"):format(tostring(game.PlaceId),M.sessionId))}
local modlog=M.modlog
-- Capture Reliability: dem moi lan hook nhin thay / ghi / loi / bo qua (muc phien, khong reset moi lan quet)
M.capture={startedAt=os.clock(),namecallSeen=0,hookEntered=0,recorded=0,recordErrors=0,lastError=nil,skipChecker=0,noRemote=0,notAlive=0,rawCapDrops=0,rawInCapDrops=0,seq=0,hookVerified=nil,directEntered=0,directSkippedDup=0,inSeq=0,recCostN=0,recCostSum=0,recCostMax=0,frames=0,frameSum=0,frameMax=0,framesOver50=0,framesOver100=0}
local capture=M.capture
capture.spill=RUM.Spill.new({append=function(n,t) return RUM.Storage.append(n,t) end,encode=function(r) return RUM.Util.jenc(r) end})
local MOD_MAX=20000
local COMM_MAX_EVENTS=6000
local COMM_MAX_OBS=800
local COMM_MAX_RAW=1200
function M.setRawCap(n) COMM_MAX_RAW=tonumber(n) or 1200 end
local COMM_MAX_SERIES_KEYS=80
local COMM_MAX_SERIES_PTS=60
local COMM_MAX_NOTICES=300
local COMM_MAX_REMOTES=600
local OBS_WINDOW=2.0
local OBS_POLL=0.2
local OBS_MIN=0.8      -- cua so toi thieu khi trang thai da doi roi on dinh
local OBS_MAX=4.0      -- cua so toi da khi trang thai van dang doi luc het OBS_WINDOW
local OBS_SETTLE=0.8   -- thoi gian khong doi de coi la on dinh
local OBS_STILL=0.6    -- doi trong khoang nay truoc luc het cua so => keo dai
local OBS_MAX_PENDING=6
local OBS_MIN_GAP=0.25
local REMOTE_CLASS={RemoteEvent=true,RemoteFunction=true,UnreliableRemoteEvent=true,BindableEvent=true,BindableFunction=true}

local function alive() return comm.active and not closed end
local function tail(path,n)
    local segs={}
    for s in tostring(path):gmatch("[^%.]+") do segs[#segs+1]=s end
    local from=math.max(1,#segs-n+1)
    return table.concat(segs,".",from,#segs)
end
local function ser(v,d)
    d=d or 0
    local t=typeof(v)
    if t=="string" then
        local s=(v:gsub("%c"," "))
        if #s>80 then s=s:sub(1,80).."..." end
        return '"'..s..'"'
    elseif t=="number" or t=="boolean" or t=="nil" then return tostring(v)
    elseif t=="Instance" then return "<"..v.ClassName..":"..tail(safePath(v),2)..">"
    elseif t=="table" then
        if d>=2 then return "{...}" end
        local parts,n={}, 0
        for k,val in pairs(v) do
            n=n+1
            if n>8 then parts[#parts+1]="...";break end
            parts[#parts+1]=((type(k)=="number") and "" or (tostring(k).."="))..ser(val,d+1)
        end
        return "{"..table.concat(parts,", ").."}"
    else
        local ok,s=pcall(tostring,v)
        return t..":"..(ok and s or "?")
    end
end
local function serArgs(a)
    local o={}
    for i=1,(a.n or #a) do o[i]=ser(a[i]) end
    return table.concat(o,", ")
end
local function typeSig(a)
    local o={}
    for i=1,(a.n or #a) do o[i]=typeof(a[i]) end
    return "("..table.concat(o,", ")..")"
end

-- V8.3: ma hoa tham so co cau truc (giu kieu + noi dung bang), gioi han do sau/so khoa/do dai.
local ENC_MAX_DEPTH=3
local ENC_MAX_KEYS=24
local ENC_MAX_STR=200
local ENC_MAX_NODES=150
local ENC_ARGS_MAX=16
-- Gioi han cua ban ma hoa DAY DU (ghi dia): van co gioi han de khong treo game, nhung MOI lan cat deu duoc ghi ly do trong `truncated`
local ENC_FULL={depth=14,keys=4000,str=65536,nodes=20000,args=64}
local function encMark(budget,why)
    budget.lossy=true
    local t=budget.trunc
    if t then t[why]=(t[why] or 0)+1 end
end
local function encArg(v,d,budget)
    budget.n=budget.n+1
    if budget.n>(budget.maxNodes or ENC_MAX_NODES) then budget.cut=true;encMark(budget,"nodes");return {_t="cut"} end
    local mD,mK,mS=budget.maxDepth or ENC_MAX_DEPTH,budget.maxKeys or ENC_MAX_KEYS,budget.maxStr or ENC_MAX_STR
    local t=typeof(v)
    if t=="nil" then return {_t="nil"} end
    if t=="string" then
        if #v>mS then encMark(budget,"string");return {_t="string",value=v:sub(1,mS),fullLength=#v} end
        return v
    end
    if t=="boolean" then return v end
    if t=="number" then
        local ok,r=pcall(encodeValue,v)
        return ok and r or tostring(v)
    end
    if t=="table" then
        if d>=mD then encMark(budget,"depth");return {_t="table",truncated="depth"} end
        local n=0
        for _ in pairs(v) do n=n+1;if n>mK then break end end
        local isArr=#v>0 and n==#v
        if isArr then
            local items={}
            for i=1,math.min(#v,mK) do items[i]=encArg(v[i],d+1,budget) end
            if #v>mK then encMark(budget,"array") end
            return {_t="array",length=#v,items=items,truncated=(#v>mK) or nil}
        end
        local fields,c,trunc={}, 0,false
        for k,val in pairs(v) do
            c=c+1
            if c>mK then trunc=true;encMark(budget,"fields");break end
            fields[typeof(k)=="string" and k or ("["..tostring(k).."]")]=encArg(val,d+1,budget)
        end
        return {_t="table",fields=fields,truncated=trunc or nil}
    end
    local ok,r=pcall(encodeValue,v)
    if ok then
        if type(r)=="table" then r._t=r._t or t end
        return r
    end
    return {_t=t}
end
-- Ban ma hoa gioi han (RAM). `lossy=true` khi BAT KY phan nao bi cat (ke ca khi snapshot ban dau da cat).
local function encodeArgs(a)
    local out,budget={}, {n=0}
    local total=a.n or #a
    for i=1,math.min(total,ENC_ARGS_MAX) do
        local ok,r=pcall(encArg,a[i],0,budget)
        out[tostring(i)]=ok and r or {_t="encode_error"}
        if not ok then budget.lossy=true end
    end
    return {argc=total,values=out,truncated=(total>ENC_ARGS_MAX or budget.cut) or nil,lossy=(total>ENC_ARGS_MAX or budget.lossy or a.snapLossy) or nil}
end
-- Ban ma hoa DAY DU: gioi han rong hon nhieu; neu van cat thi `truncated` liet ke ly do va so lan
local function encodeArgsFull(a)
    local out,budget={}, {n=0,maxNodes=ENC_FULL.nodes,maxDepth=ENC_FULL.depth,maxKeys=ENC_FULL.keys,maxStr=ENC_FULL.str,trunc={}}
    local total=a.n or #a
    for i=1,math.min(total,ENC_FULL.args) do
        local ok,r=pcall(encArg,a[i],0,budget)
        out[tostring(i)]=ok and r or {_t="encode_error"}
        if not ok then budget.trunc.encode_error=(budget.trunc.encode_error or 0)+1 end
    end
    if total>ENC_FULL.args then budget.trunc.args=total-ENC_FULL.args end
    if a.snapLossy then budget.trunc.snapshot=1 end
    local has=next(budget.trunc)~=nil
    return {argc=total,values=out,truncated=has and budget.trunc or nil}
end
local MULT={K=1e3,M=1e6,B=1e9,T=1e12}
local function parseNum(text)
    local s=tostring(text):gsub(",",""):gsub("^%s+",""):gsub("%s+$","")
    local a,b=s:match("^%$?%s*(%-?%d+%.?%d*)%s*/%s*%$?%s*(%d+%.?%d*)$")
    if a then return tonumber(a),tonumber(b) end
    local n,suf=s:match("^%$?%s*(%-?%d+%.?%d*)%s*([KkMmBbTt]?)$")
    if n then return tonumber(n)*(MULT[(suf or ""):upper()] or 1),nil end
    return nil
end

-- thong bao that bai / phan thuong (chi luu cau khop mau, khong luu van ban UI khac)
local FAIL_WORDS={"not enough","cannot","can't","cant","insufficient","invalid","failed","fail","locked","too far","need more","already","full","cooldown","please wait","require","unavailable"}
local REWARD_WORDS={"reward","received","claimed","you got","obtained","you found","collected"}
local function classifyText(t)
    local l=tostring(t):lower()
    for _,w in ipairs(FAIL_WORDS) do if l:find(w,1,true) then return "failure" end end
    for _,w in ipairs(REWARD_WORDS) do if l:find(w,1,true) then return "reward" end end
    if l:find("^%+%s*%d") then return "reward" end
    return nil
end
local function pushNotice(n)
    local list=comm.notices
    list[#list+1]=n
    if #list>COMM_MAX_NOTICES then table.remove(list,1) end
end

local watchedLbl=setmetatable({},{__mode="k"})
local lblThrottle=setmetatable({},{__mode="k"})
local lblCount=0
local function onLabel(l)
    if not alive() then return end
    local okT,txt=pcall(function() return l.Text end)
    if not okT or type(txt)~="string" or #txt==0 or #txt>120 then return end
    if parseNum(txt) then return end
    local kind=classifyText(txt)
    if not kind then return end
    local t=os.clock()
    if t-(lblThrottle[l] or 0)<0.4 then return end
    lblThrottle[l]=t
    pushNotice({c=t,kind=kind,text=(txt:gsub("%s+"," ")),path=tail(safePath(l),3),source="ui"})
end
local function watchLabel(l)
    if watchedLbl[l] or lblCount>600 then return end
    if l==screen or l:IsDescendantOf(screen) then return end
    watchedLbl[l]=true
    lblCount=lblCount+1
    pcall(function() on(l:GetPropertyChangedSignal("Text"),function() onLabel(l) end) end)
    local okT,txt=pcall(function() return l.Text end)
    if okT and type(txt)=="string" and classifyText(txt) then
        pcall(function() on(l:GetPropertyChangedSignal("Visible"),function() if l.Visible then onLabel(l) end end) end)
    end
end

-- snapshot nhe de so truoc/sau moi lan game goi Remote
local numLabels,lastLblRefresh={}, -99
local lblKey=setmetatable({},{__mode="k"})
local function refreshNumLabels()
    if os.clock()-lastLblRefresh<5 then return end
    lastLblRefresh=os.clock()
    numLabels={}
    local pg=LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if not pg then return end
    local n=0
    for _,d in ipairs(pg:GetDescendants()) do
        if (d:IsA("TextLabel") or d:IsA("TextButton")) and d~=screen and not d:IsDescendantOf(screen) then
            local okT,txt=pcall(function() return d.Text end)
            if okT and type(txt)=="string" and parseNum(txt) then
                numLabels[#numLabels+1]=d
                n=n+1
                if n>=200 then break end
            end
        end
    end
end
function M.snapshot()
    local s={}
    local stats=LocalPlayer:FindFirstChild("leaderstats")
    if stats then
        for _,v in ipairs(stats:GetChildren()) do
            if v:IsA("ValueBase") then
                local ok,val=pcall(function() return v.Value end)
                if ok and (type(val)=="number" or type(val)=="boolean") then s["leaderstats."..v.Name]=val end
            end
        end
    end
    local function attrs(inst,prefix)
        local ok,a=pcall(function() return inst:GetAttributes() end)
        if ok and type(a)=="table" then
            for k,v in pairs(a) do
                if type(v)=="number" or type(v)=="boolean" then s[prefix..k]=v end
            end
        end
    end
    attrs(LocalPlayer,"PlayerAttr.")
    local ch=LocalPlayer.Character
    if ch then
        attrs(ch,"CharAttr.")
        local hum=ch:FindFirstChildOfClass("Humanoid")
        if hum then
            s["Humanoid.Health"]=math.floor(hum.Health)
            s["Humanoid.MaxHealth"]=hum.MaxHealth
            s["Humanoid.WalkSpeed"]=hum.WalkSpeed
        end
    end
    local names={}
    local bp=LocalPlayer:FindFirstChildOfClass("Backpack")
    if bp then for _,t in ipairs(bp:GetChildren()) do names[#names+1]=t.Name end end
    if ch then for _,t in ipairs(ch:GetChildren()) do if t:IsA("Tool") then names[#names+1]=t.Name.."*" end end end
    table.sort(names)
    s["Tools.count"]=#names
    s["Tools.names"]=table.concat(names,","):sub(1,200)
    refreshNumLabels()
    for _,l in ipairs(numLabels) do
        if l.Parent then
            local okT,txt=pcall(function() return l.Text end)
            if okT then
                local v=parseNum(txt)
                if v then
                    local k=lblKey[l]
                    if not k then k="UI."..tail(safePath(l),3);lblKey[l]=k end
                    s[k]=v
                end
            end
        end
    end
    return s
end
local changeHist={}
local function isNoisy(k)
    local h=changeHist[k]
    if not h then return false end
    local n=0
    for i=1,#h do if h:sub(i,i)=="1" then n=n+1 end end
    return n>=4
end
function M.diff(a,b)
    local d={}
    for k,v in pairs(b) do if a[k]~=v and not isNoisy(k) then d[k]={a[k],v} end end
    for k,v in pairs(a) do if b[k]==nil and not isNoisy(k) then d[k]={v,nil} end end
    return d
end

-- thong ke theo Remote
local remoteIds,remoteSeq=setmetatable({},{__mode="k"}),0
local function remoteIdOf(inst)
    local id=remoteIds[inst]
    if not id then remoteSeq=remoteSeq+1;id=("R%05d"):format(remoteSeq);remoteIds[inst]=id end
    return id
end
M.remoteIdOf=remoteIdOf
function M.beginScan(scanId)
    comm.scanId=scanId
    comm.events={};comm.remotes={};comm.obs={};comm.notices={}
    comm.rawCalls={};comm.rawDropped=0;comm.rawSeq=0;comm.unobserved=0;comm.rawIncoming={};comm.rawInDropped=0;comm.lastOut=nil;comm.series={};comm.seriesDropped=0
    comm.dropped=0;comm.pendingObs=0;comm.startedAt=os.clock()
end
local function getRemote(inst,path,cls)
    local key=remoteIdOf(inst)
    local r=comm.remotes[key]
    if not r then
        local count=0
        for _ in pairs(comm.remotes) do count=count+1 if count>=COMM_MAX_REMOTES then return nil end end
        r={remoteId=key,argSchema={},path=path,className=cls,out=0,inn=0,ret=0,sigs={},samples={},times={},obs=0,
            outcomes={state_changed=0,no_change=0,failure_message=0},history={},argOutcomes={},deltas={},failureNotices={}}
        comm.remotes[key]=r
    end
    return r
end
local function pushEvent(e)
    local ev=comm.events
    if #ev>=COMM_MAX_EVENTS then comm.dropped=comm.dropped+1;return end
    ev[#ev+1]=e
end

local function compactDiff(d)
    local out,n={}, 0
    for k,v in pairs(d) do
        n=n+1
        if n>20 then break end
        local function cv(x) if type(x)=="string" then return x:sub(1,60) end return x end
        out[k]={before=cv(v[1]),after=cv(v[2])}
    end
    return out
end
local function numericOnly(s)
    local out,n={}, 0
    for k,v in pairs(s) do
        if type(v)=="number" and not isNoisy(k) then
            n=n+1
            if n>60 then break end
            out[k]=v
        end
    end
    return out
end

-- mot lan doc state dung chung cho cac lan quan sat dong thoi (giam CPU khi game goi remote don dap)
M.snapShare=RUM.Util.sharedReader(function() return M.snapshot() end,os.clock,OBS_POLL*0.9)
function M.snapStats() return {taken=M.snapShare.taken,shared=M.snapShare.shared} end
function M.observeCall(r,e,argS)
    if not alive() then return end
    if comm.pendingObs>=OBS_MAX_PENDING then
        comm.unobserved=comm.unobserved+1
        if e.raw then e.raw.outcome="not_observed";e.raw.skipReason="too_many_pending_observations" end
        return
    end
    if r.lastObsC and e.c-r.lastObsC<OBS_MIN_GAP then
        comm.unobserved=comm.unobserved+1
        if e.raw then e.raw.outcome="not_observed";e.raw.skipReason="min_gap_per_remote" end
        return
    end
    r.lastObsC=e.c
    comm.pendingObs=comm.pendingObs+1
    local ok,err=pcall(function()
        local started=os.clock()
        local pre=M.snapshot()
        M.snapShare.seed(pre,started)
        local final,first={}, nil
        local lastSig,settled="0:0",nil
        local winUsed,stillOpen=OBS_WINDOW,false
        local function diffSig(d)
            local n,acc=0,0
            for k,v in pairs(d) do
                n=n+1
                local x=v[2]
                if type(x)=="number" and x==x and x~=math.huge and x~=-math.huge then acc=acc+x
                elseif type(x)=="string" then acc=acc+#x end
            end
            return n..":"..acc
        end
        -- cua so thich nghi: da doi roi on dinh >= OBS_SETTLE thi dung som; con doi luc het OBS_WINDOW thi keo dai toi OBS_MAX; khong doi gi thi cho du OBS_WINDOW
        while alive() do
            task.wait(OBS_POLL)
            local el=os.clock()-started
            local d=M.diff(pre,M.snapShare.get(started))
            if next(d) and not first then first=el end
            local sg=diffSig(d)
            if sg~=lastSig then lastSig=sg;settled=el end
            final=d
            winUsed=el
            if next(d) and settled and el>=OBS_MIN and el-settled>=OBS_SETTLE then break end
            if el>=OBS_WINDOW then
                local changing=settled~=nil and el-settled<OBS_STILL
                if not changing then break end
                if el>=OBS_MAX then stillOpen=true;break end
            end
        end
        local notes,hasFail={}, false
        local nowC=os.clock()
        for _,n in ipairs(comm.notices) do
            if n.c>=e.c and n.c<=nowC then
                notes[#notes+1]=n
                if n.kind=="failure" then hasFail=true end
            end
        end
        local outcome="no_change"
        if next(final) then outcome="state_changed" elseif hasFail then outcome="failure_message" end
        e.outcome=outcome
        r.obs=r.obs+1
        r.outcomes[outcome]=(r.outcomes[outcome] or 0)+1
        local prePlain=numericOnly(pre)
        if #r.history<40 then r.history[#r.history+1]={outcome=outcome,pre=prePlain} end
        local ak=argS:sub(1,60)
        local ao=r.argOutcomes[ak]
        if not ao then
            local c=0
            for _ in pairs(r.argOutcomes) do c=c+1 end
            if c<30 then ao={state_changed=0,no_change=0,failure_message=0};r.argOutcomes[ak]=ao end
        end
        if ao then ao[outcome]=ao[outcome]+1 end
        if outcome=="state_changed" then
            for k,v in pairs(final) do
                if type(v[1])=="number" and type(v[2])=="number" then
                    local dl=r.deltas[k]
                    if not dl then dl={n=0,sum=0,min=math.huge,max=-math.huge};r.deltas[k]=dl end
                    local x=v[2]-v[1]
                    dl.n=dl.n+1;dl.sum=dl.sum+x
                    if x<dl.min then dl.min=x end
                    if x>dl.max then dl.max=x end
                end
            end
        end
        local texts={}
        for _,n in ipairs(notes) do
            texts[#texts+1]={kind=n.kind,text=n.text,source=n.source}
            if n.kind=="failure" and #r.failureNotices<6 then
                local dup=false
                for _,t in ipairs(r.failureNotices) do if t==n.text then dup=true end end
                if not dup then r.failureNotices[#r.failureNotices+1]=n.text end
            end
            if #texts>=4 then break end
        end
        if e.raw then
            local capped,cc,trunc={},0,false
            for k,v in pairs(prePlain) do
                cc=cc+1
                if cc>80 then trunc=true;break end
                capped[k]=v
            end
            e.raw.observed=true
            e.raw.outcome=outcome
            e.raw.preState=capped
            e.raw.preStateTruncated=trunc or nil
            e.raw.stateDiff=compactDiff(final)
            e.raw.latency=first and roundTo(first,2) or nil
            e.raw.settle=settled and roundTo(settled,2) or nil
            e.raw.window=roundTo(winUsed,2)
            e.raw.settleOpen=stillOpen or nil
            e.raw.notices=texts
            do
                local rc2=comm.rawCalls
                local conf=0
                for i=#rc2,1,-1 do
                    local o=rc2[i]
                    if o.t<e.raw.t-1 then break end
                    if o~=e.raw and o.t<=e.raw.t+winUsed then conf=conf+1 end
                end
                if conf>0 then e.raw.concurrentCalls=conf end
            end
        end
        local list=(e.scanId==comm.scanId) and comm.obs or {}
        list[#list+1]={remote=r.path,remoteId=r.remoteId,t=roundTo(e.c-comm.startedAt,2),args=argS:sub(1,120),outcome=outcome,
            latency=first and roundTo(first,2) or nil,diff=compactDiff(final),notices=texts}
        if #list>COMM_MAX_OBS then table.remove(list,1) end
    end)
    comm.pendingObs=math.max(0,comm.pendingObs-1)
end

local SCHEMA_MAX_POS=8
local SCHEMA_MAX_FIELDS=20
local function trackValue(s,t,v)
    s.types[t]=(s.types[t] or 0)+1
    s.samples=s.samples+1
    if t=="number" and v==v then
        if not s.min or v<s.min then s.min=v end
        if not s.max or v>s.max then s.max=v end
    end
    if t=="number" or t=="boolean" or (t=="string" and #v<=24) then
        local key=tostring(v)
        if not s.distinct[key] then
            if s.distinctN<12 then s.distinct[key]=true;s.distinctN=s.distinctN+1 else s.overflow=true end
        end
    elseif t=="string" then
        s.longStrings=(s.longStrings or 0)+1
    elseif t=="Instance" then
        local okC,cn=pcall(function() return v.ClassName end)
        if okC then s.instanceClass=cn end
    end
end
local function newSlot() return {types={},samples=0,distinct={},distinctN=0} end
local function updateSchema(r,args)
    local total=args.n or #args
    r.argCountSeen=r.argCountSeen or {}
    local ck=tostring(total)
    r.argCountSeen[ck]=(r.argCountSeen[ck] or 0)+1
    for i=1,math.min(total,SCHEMA_MAX_POS) do
        local v=args[i]
        local t=typeof(v)
        local s=r.argSchema[i]
        if not s then s=newSlot();r.argSchema[i]=s end
        trackValue(s,t,v)
        if t=="table" then
            s.tableCalls=(s.tableCalls or 0)+1
            s.fields=s.fields or {}
            for k,fv in pairs(v) do
                local fk=(typeof(k)=="string") and k or ("["..typeof(k).."]")
                local f=s.fields[fk]
                if not f then
                    local c=0
                    for _ in pairs(s.fields) do c=c+1 end
                    if c<SCHEMA_MAX_FIELDS then f=newSlot();s.fields[fk]=f else s.fieldsOverflow=true end
                end
                if f then trackValue(f,typeof(fv),fv) end
            end
        end
    end
end
-- ===== Remote Logger tich hop: loc spam + ghi file live + hook module Shared.Remotes =====
-- Lay "ai goi": script/ham goi remote, chup dong bo ngay trong hook (khong de tre). Moi loi deu bi nuot, khong lam hong lenh goi cua game.
local function captureCaller()
    local ok,res=pcall(function()
        local out={}
        if type(debug)=="table" and type(debug.info)=="function" then
            local mySrc=debug.info(1,"s")
            for lvl=2,16 do
                local okI,src,line,fn=pcall(debug.info,lvl,"sln")
                if not okI or src==nil then break end
                if src~="[C]" and src~=mySrc then
                    out.source=tostring(src);out.line=line
                    out.func=(type(fn)=="string" and fn~="") and fn or nil
                    break
                end
            end
        end
        if type(getcallingscript)=="function" then
            local sc=getcallingscript()
            if typeof(sc)=="Instance" then out.script=safePath(sc) end
        end
        if out.source or out.script then return out end
        return nil
    end)
    return ok and res or nil
end
-- Sao chep sau tham so NGAY LUC GOI (game co the sua table sau do). Loi -> dung ban goc.
local SNAP={depth=12,keys=1000,nodes=4000}
local function deepSnap(v,d,seen,st)
    if type(v)~="table" then return v end
    if seen[v] then return seen[v] end
    local out={}
    seen[v]=out
    st.nodes=st.nodes+1
    if d>=SNAP.depth or st.nodes>SNAP.nodes then st.lossy=true;return out end
    local n=0
    for k,x in next,v do
        n=n+1
        if n>SNAP.keys then st.lossy=true;break end
        out[type(k)=="table" and tostring(k) or k]=deepSnap(x,d+1,seen,st)
    end
    return out
end
local function snapArgs(a)
    local st={nodes=0}
    local ok,res=pcall(function()
        local seen,out={}, {n=a.n or #a}
        for i=1,out.n do out[i]=deepSnap(a[i],0,seen,st) end
        return out
    end)
    if not ok then return a end
    res.snapLossy=st.lossy or nil
    return res
end
local MOD_NOISE={Data=true,Analytics=true,Leaderboards=true}
local function isNoisyName(name)
    local seg=(tostring(name):gsub("^.*%.Remotes%.",""))
    return MOD_NOISE[seg] or MOD_NOISE[seg:match("^([^%.]+)") or ""] or false
end
local function liveLine(dir,name,text)
    if closed or not modlog.liveReady or isNoisyName(name) then return end
    RUM.Storage.append(modlog.liveFile,("[%s] %s %s\n"):format(os.date("%X"),dir,tostring(text):sub(1,600)))
end
local MOD_FUNCS={"Invoke","Fire","Send","Function","Event","Get"}
local function recordMod(fname,args,res,caller)
    if not alive() then return end
    local first=args[1]
    local name=(typeof(first)=="Instance") and safePath(first) or tostring(first)
    if isNoisyName(name) then modlog.noisySkipped=modlog.noisySkipped+1;return end
    local okA,argS=pcall(serArgs,args)
    argS=okA and argS or "?"
    local okR,retS=pcall(serArgs,res)
    retS=okR and retS or "?"
    local outgoing=(fname=="Invoke" or fname=="Fire" or fname=="Send")
    liveLine(outgoing and ">>" or "..",name,("Remotes.%s(%s)  ==> %s"):format(fname,argS,retS))
    if #modlog.calls>=MOD_MAX then modlog.dropped=modlog.dropped+1;return end
    modlog.seq=modlog.seq+1
    modlog.calls[#modlog.calls+1]={callIndex=modlog.seq,scanId=comm.scanId,t=roundTo(os.clock()-modlog.startedAt,3),clock=os.date("%X"),
        layer="shared_remotes_module",caller=caller,fn=fname,remote=name,direction=outgoing and "out" or "lookup",
        args=encodeArgs(args),argsText=argS:sub(1,200),ret=encodeArgs(res),retText=retS:sub(1,200)}
end
-- ===== Coverage mo rong: Instance nil-parent, module da nap, script ngoai cay quet (chi metadata, khong doc noi dung) =====
local EXTRA_LIST_CAP=2000
local SCANNED_ROOT_SET={}
for _,n in ipairs(rootNames) do SCANNED_ROOT_SET[n]=true end
local CORE_ROOTS={CoreGui=true,CorePackages=true,RobloxReplicatedStorage=true,CoreScriptService=true,RobloxPluginGui=true}
local function describeInst(inst)
    local cls=inst.ClassName
    local okN,nm=pcall(function() return inst.Name end)
    local path=tostring(safePath(inst))
    local okD,inGame=pcall(function() return inst:IsDescendantOf(game) end)
    inGame=okD and inGame or false
    local childCount=0
    local okK,kids=pcall(function() return #inst:GetChildren() end)
    if okK then childCount=kids end
    return {className=cls,name=okN and tostring(nm) or "?",path=path,inGame=inGame,
        root=inGame and path:match("^[^%.]+") or nil,childCount=childCount,category=category(inst)}
end
local function extraAggregate(rawList,scopeOf,yield)
    local total,inScanned,omitted=0,0,0
    local byClass,groups,order={}, {}, {}
    for i,inst in ipairs(rawList) do
        if i%300==0 and yield then yield() end
        if typeof(inst)=="Instance" and inst~=screen then
            local okS,d=pcall(describeInst,inst)
            local mine=false
            if okS and d then
                local okM,res=pcall(function() return inst:IsDescendantOf(screen) end)
                mine=okM and res or false
            end
            if okS and d and not mine and not (d.root and CORE_ROOTS[d.root]) then
                total=total+1
                byClass[d.className]=(byClass[d.className] or 0)+1
                local scope=scopeOf(d)
                if not scope then
                    inScanned=inScanned+1
                else
                    local k=d.className.."|"..d.path
                    local g=groups[k]
                    if g then g.copies=g.copies+1
                    elseif #order<EXTRA_LIST_CAP then
                        g={className=d.className,name=d.name,path=d.path,scope=scope,category=d.category,childCount=d.childCount,copies=1}
                        groups[k]=g;order[#order+1]=g
                    else omitted=omitted+1 end
                end
            end
        end
    end
    table.sort(order,function(a,b) if a.path~=b.path then return a.path<b.path end return a.className<b.className end)
    local arr={}
    for c,n in pairs(byClass) do arr[#arr+1]={className=c,count=n} end
    table.sort(arr,function(a,b) if a.count~=b.count then return a.count>b.count end return a.className<b.className end)
    while #arr>40 do arr[#arr]=nil end
    return {supported=true,total=total,listed=#order,listCap=EXTRA_LIST_CAP,omitted=omitted,inScannedRoots=inScanned,byClass=arr,items=order}
end
function M.collectExtra(yield)
    local function run(name,fn,scopeOf)
        if type(fn)~="function" then return {supported=false,reason="executor khong co "..name} end
        local ok,res=pcall(fn)
        if not ok or type(res)~="table" then return {supported=true,failed=true,error=tostring(res):sub(1,160)} end
        local okA,agg=pcall(extraAggregate,res,scopeOf,yield)
        if not okA then return {supported=true,failed=true,error=tostring(agg):sub(1,160)} end
        return agg
    end
    local function outsideScope(d)
        if not d.inGame then return "nil_parent" end
        if not SCANNED_ROOT_SET[d.root or ""] then return "outside_scanned_roots" end
        return nil
    end
    local out={schema="RUM_EXTRA_COVERAGE_V1",
        nilInstances=run("getnilinstances",getnilinstances,function() return "nil_parent" end),
        modules=run("getloadedmodules",getloadedmodules,outsideScope),
        scripts=run("getscripts",getscripts,outsideScope)}
    local sup,bad=0,0
    for _,k in ipairs({"nilInstances","modules","scripts"}) do
        if out[k].supported and not out[k].failed then sup=sup+1 else bad=bad+1 end
    end
    out.status=(bad==0) and "ok" or (sup==0 and "unsupported_or_failed" or "partial")
    local function brief(x) if not x.supported then return "n/a" end if x.failed then return "loi" end return x.listed.."/"..x.total end
    out.summary=("nil=%s modules=%s scripts=%s (listed/total; core scripts bi loai)"):format(brief(out.nilInstances),brief(out.modules),brief(out.scripts))
    out.note="Chi metadata (class/ten/path/so con); khong doc source hay thuoc tinh. Chi liet ke muc nil-parent hoac nam ngoai cac root da quet; core scripts (CoreGui/CorePackages...) bi loai."
    return out
end

function M.startModuleHook()
    if type(writefile)=="function" and type(appendfile)=="function" then
        modlog.liveReady=(RUM.Storage.write(modlog.liveFile,"",{raw=true}))
    end
    -- go hook khi dong scanner (cleanup goi :Disconnect() tren moi phan tu cua connections)
    connections[#connections+1]={Disconnect=function()
        for _,f in ipairs(modlog.restore) do pcall(f) end
        modlog.restore={}
    end}
    task.spawn(function()
        local ok,err=pcall(function()
            local RS=game:GetService("ReplicatedStorage")
            local shared=RS:WaitForChild("Shared",10)
            local mod=shared and shared:WaitForChild("Remotes",10)
            if not mod or not mod:IsA("ModuleScript") then modlog.status="not_found: ReplicatedStorage.Shared.Remotes (game nay co the khong dung module nay)";return end
            local okR,R=pcall(require,mod)
            if not okR or type(R)~="table" then modlog.status="require_failed: "..tostring(R):sub(1,120);return end
            for _,fname in ipairs(MOD_FUNCS) do
                local orig=rawget(R,fname)
                if type(orig)=="function" then
                    local wrapper=function(...)
                        local caller=captureCaller()
                        local snapA=snapArgs(table.pack(...))
                        local res=table.pack(orig(...))
                        pcall(recordMod,fname,snapA,snapArgs(res),caller)
                        return table.unpack(res,1,res.n)
                    end
                    if pcall(function() R[fname]=wrapper end) then
                        modlog.hooked[#modlog.hooked+1]=fname
                        modlog.restore[#modlog.restore+1]=function() if rawget(R,fname)==wrapper then R[fname]=orig end end
                    end
                end
            end
            modlog.status=#modlog.hooked>0 and ("hooked: "..table.concat(modlog.hooked,",")) or "no_hookable_functions"
        end)
        if not ok then modlog.status="hook_error: "..tostring(err):sub(1,120) end
    end)
end

function M.srvNow()
    local ok,v=pcall(function() return workspace:GetServerTimeNow() end)
    if ok and type(v)=="number" then return v end
    return nil
end
local function recordOut(remote,cls,method,args,ret,caller,via,dur)
    if not alive() then capture.notAlive=capture.notAlive+1;return end
    local path=safePath(remote)
    local r=getRemote(remote,path,cls)
    if not r then comm.dropped=comm.dropped+1;capture.noRemote=capture.noRemote+1;return end
    r.out=r.out+1
    pcall(updateSchema,r,args)
    if caller then
        local ck=tostring(caller.script or caller.source).."|"..tostring(caller.func or "?")
        r.callers=r.callers or {}
        local cr=r.callers[ck]
        if cr then cr.count=cr.count+1
        else
            local cnt=0
            for _ in pairs(r.callers) do cnt=cnt+1 end
            if cnt<8 then r.callers[ck]={script=caller.script,source=caller.source,func=caller.func,line=caller.line,count=1}
            else r.callersOverflow=(r.callersOverflow or 0)+1 end
        end
    end
    local c=os.clock()
    r.firstC=r.firstC or c
    r.lastC=c
    r.times[#r.times+1]=c
    if #r.times>80 then table.remove(r.times,1) end
    local okA,argS=pcall(serArgs,args)
    argS=okA and argS or "?"
    local sig=method.." "..typeSig(args)
    r.sigs[sig]=(r.sigs[sig] or 0)+1
    if #r.samples<4 then r.samples[#r.samples+1]={dir="out",args=argS:sub(1,200)} end
    local e={c=c,dir="out",scanId=comm.scanId,remoteId=r.remoteId,method=method,path=path,className=cls,args=argS:sub(1,200),sig=sig,invokeSeconds=dur}
    do
        local fz=RUM.V11.fuzzAllow
        if fz and (fz.allowAll or fz.remotes[path]) and not RUM.V11.fuzzBusy then
            r.fuzzInst=remote
            r.fuzzSamples=r.fuzzSamples or {}
            r.fuzzSamples[#r.fuzzSamples+1]={args=args,method=method,via=via}
            while #r.fuzzSamples>2 do table.remove(r.fuzzSamples,1) end
            if RUM.V11.fuzzAutoRun and not r.fuzzQueued and not r.fuzzAutoDone and type(RUM.V11.queueAutoFuzz)=="function" then
                r.fuzzQueued=true
                task.defer(RUM.V11.queueAutoFuzz,path)
            end
        end
    end
    if ret then
        local okR,rs=pcall(serArgs,ret)
        e.ret=(okR and rs or "?"):sub(1,200)
        r.ret=r.ret+1
    end
    liveLine(">>",path,("%s:%s(%s)%s"):format(path,method,argS,e.ret and ("  ==> "..e.ret) or "")..(caller and ("  @"..tostring(caller.source or caller.script)..":"..tostring(caller.line or "?")) or ""))
    -- Raw Logger: moi lan goi hook thay deu vao hang doi ghi dia (khong phu thuoc gioi han RAM)
    capture.seq=capture.seq+1
    local sv=M.srvNow()
    local xa=encodeArgs(args)
    local vxa=ret and encodeArgs(ret) or nil
    if capture.spill.enabled then
        local al=ActionBus.last
        local xf,vxf
        if xa.lossy then local okF,rF=pcall(encodeArgsFull,args);if okF then xf=rF end end
        if vxa and vxa.lossy then local okF,rF=pcall(encodeArgsFull,ret);if okF then vxf=rF end end
        capture.spill.push({k="out",i=capture.seq,t=roundTo(c-comm.startedAt,3),c=roundTo(c,3),w=via or "namecall",r=path,m=method,cl=cls,u=comm.scanId,a=argS:sub(1,200),x=xa,xf=xf,vx=vxa,vxf=vxf,v=e.ret,d=dur and roundTo(dur,4) or nil,sv=sv,
            s=caller and (tostring(caller.source or caller.script)..":"..tostring(caller.line or "?")) or nil,
            g=(al and c>=al.c and c-al.c<=1.5) and (tostring(al.kind)..":"..tostring(al.label or al.path)) or nil})
    end
    -- V8.3: ghi dong tho cho MOI lan goi (khong phu thuoc co quan sat hay khong)
    local rc=comm.rawCalls
    if #rc<COMM_MAX_RAW then
        comm.rawSeq=comm.rawSeq+1
        local raw={callIndex=comm.rawSeq,seq=capture.seq,remoteId=r.remoteId,remote=path,className=cls,t=roundTo(c-comm.startedAt,3),clock=roundTo(c,3),method=method,
            args=xa,argsText=argS:sub(1,200),observed=false,invokeSeconds=dur and roundTo(dur,4) or nil,serverTime=sv}
        if ret then
            raw.ret=vxa
            raw.retText=e.ret
        end
        local act=ActionBus.last
        if act and c>=act.c and c-act.c<=1.5 then
            raw.trigger={kind=act.kind,path=act.path,label=act.label,ageSeconds=roundTo(c-act.c,2)}
        end
        raw.caller=caller
        raw.via=via or "namecall"
        rc[#rc+1]=raw
        e.raw=raw
    else
        comm.rawDropped=comm.rawDropped+1
        capture.rawCapDrops=capture.rawCapDrops+1
    end
    comm.lastOut={c=c,raw=e.raw}
    pushEvent(e)
    task.spawn(M.observeCall,r,e,argS)
end
-- ghi an toan: loi trong ham ghi duoc dem thay vi mat am tham
function M.safeOut(...)
    local t0=os.clock()
    local ok,err=pcall(recordOut,...)
    local dt=os.clock()-t0
    capture.recCostN=capture.recCostN+1;capture.recCostSum=capture.recCostSum+dt
    if dt>capture.recCostMax then capture.recCostMax=dt end
    if ok then capture.recorded=capture.recorded+1
    else capture.recordErrors=capture.recordErrors+1;capture.lastError=tostring(err):sub(1,100) end
end
local function recordIn(remote,args,ret,imethod)
    if not alive() then return end
    local path=safePath(remote)
    local r=getRemote(remote,path,remote.ClassName)
    if not r then comm.dropped=comm.dropped+1;return end
    r.inn=r.inn+1
    capture.inSeq=capture.inSeq+1
    local iseq=capture.inSeq
    local c=os.clock()
    r.firstC=r.firstC or c
    r.lastC=c
    local okA,argS=pcall(serArgs,args)
    argS=okA and argS or "?"
    local xa=encodeArgs(args)
    local isv=M.srvNow()
    local ixr=ret and encodeArgs(ret) or nil
    local sig=(imethod or "OnClientEvent").." "..typeSig(args)
    r.sigs[sig]=(r.sigs[sig] or 0)+1
    if #r.samples<4 then r.samples[#r.samples+1]={dir="in",args=argS:sub(1,200)} end
    do
        local ri=comm.rawIncoming
        if #ri<COMM_MAX_RAW then
            local inr={seq=iseq,t=roundTo(c-comm.startedAt,3),clock=roundTo(c,3),remoteId=r.remoteId,remote=path,className=remote.ClassName,args=xa,argsText=argS:sub(1,200),method=imethod,ret=ixr,serverTime=isv}
            local lo=comm.lastOut
            if lo and lo.raw and c>=lo.c and c-lo.c<=2 then
                inr.respondsTo=lo.raw.callIndex
                inr.latencySeconds=roundTo(c-lo.c,3)
                inr.link="temporal_within_2s_not_proof"
                lo.raw.responses=lo.raw.responses or {}
                if #lo.raw.responses<5 then lo.raw.responses[#lo.raw.responses+1]={remote=path,remoteId=r.remoteId,latency=inr.latencySeconds} end
            end
            ri[#ri+1]=inr
        else
            comm.rawInDropped=comm.rawInDropped+1
            capture.rawInCapDrops=capture.rawInCapDrops+1
        end
    end
    if capture.spill.enabled then
        local xf
        if xa.lossy then local okF,rF=pcall(encodeArgsFull,args);if okF then xf=rF end end
        capture.spill.push({k="in",i=iseq,t=roundTo(c-comm.startedAt,3),c=roundTo(c,3),r=path,cl=remote.ClassName,u=comm.scanId,a=argS:sub(1,200),x=xa,xf=xf,m=imethod,vx=ixr,sv=isv})
    end
    liveLine("<<",path,path.."("..argS..")")
    pushEvent({c=c,dir="in",scanId=comm.scanId,remoteId=r.remoteId,method=imethod or "OnClientEvent",path=path,className=remote.ClassName,args=argS:sub(1,200),sig=sig})
    local kind=classifyText(argS)
    if kind then pushNotice({c=c,kind=kind,text=argS:sub(1,120),path=tail(path,3),source="remote"}) end
end

local attached=setmetatable({},{__mode="k"})
local invHooked=setmetatable({},{__mode="k"})
-- OnClientInvoke: chi khi bat V11.hookInvokeCb; hook CHINH ham callback cua game (khong ghi de thuoc tinh), goi ham goc va tra ve nguyen gia tri
function M.attachInvoke(inst)
    if invHooked[inst] or not RUM.V11.hookInvokeCb then return end
    if type(getcallbackvalue)~="function" or type(hookfunction)~="function" then return end
    local okc,cb=pcall(getcallbackvalue,inst,"OnClientInvoke")
    if not okc or type(cb)~="function" then return end
    invHooked[inst]=true
    local old
    local wrapf=newcclosure or function(f) return f end
    local okh=pcall(function()
        old=hookfunction(cb,wrapf(function(...)
            local a=table.pack(...)
            local res=table.pack(old(...))
            if alive() then task.defer(recordIn,inst,snapArgs(a),snapArgs(res),"OnClientInvoke") end
            return table.unpack(res,1,res.n)
        end))
    end)
    if not okh or not old then invHooked[inst]=nil end
end
function M.attach(inst)
    if inst.ClassName=="RemoteFunction" then return M.attachInvoke(inst) end
    if attached[inst] then return end
    local cn=inst.ClassName
    if cn~="RemoteEvent" and cn~="UnreliableRemoteEvent" then return end
    attached[inst]=true
    pcall(function() on(inst.OnClientEvent,function(...) recordIn(inst,table.pack(...)) end) end)
end
function M.connCount(inst)
    if type(getconnections)~="function" then return nil end
    local cn=inst.ClassName
    if cn~="RemoteEvent" and cn~="UnreliableRemoteEvent" then return nil end
    local ok,c=pcall(getconnections,inst.OnClientEvent)
    if ok and type(c)=="table" then return math.max(0,#c-(attached[inst] and 1 or 0)) end
    return nil
end

local function recordSeries(k,v,pv)
    local s=comm.series[k]
    local t=roundTo(os.clock()-comm.startedAt,1)
    if not s then
        local c=0
        for _ in pairs(comm.series) do c=c+1 end
        if c>=COMM_MAX_SERIES_KEYS then comm.seriesDropped=comm.seriesDropped+1;return end
        s={}
        comm.series[k]=s
        if type(pv)=="number" then s[1]={t=t-1,v=pv} end
    end
    s[#s+1]={t=t,v=v}
    if #s>COMM_MAX_SERIES_PTS then table.remove(s,1) end
end
function M.spillInit()
    local sp=capture.spill
    if type(writefile)~="function" or type(appendfile)~="function" then sp.disabledReason="fs_unavailable";return end
    local file=("RUM_MASTER_%s_%s_10_REMOTE_RAW.jsonl"):format(tostring(game.PlaceId),M.sessionId)
    if RUM.Storage.write(file,"",{raw=true}) then
        sp.start(file)
        sp.push({k="hdr",schema="RUM_REMOTE_RAW_V1",session=M.sessionId,place=game.PlaceId,startedUtc=RUM.Util.utc(),startedUnix=os.time(),clockSync={osClock=os.clock(),serverNow=M.srvNow(),tick=(type(tick)=="function") and tick() or nil}})
    else sp.disabledReason="write_failed" end
end
function M.compatEnv()
    local env={hookmetamethod=type(hookmetamethod)=="function",getnamecallmethod=type(getnamecallmethod)=="function",setnamecallmethod=type(setnamecallmethod)=="function",
        newcclosure=type(newcclosure)=="function",checkcaller=type(checkcaller)=="function",hookfunction=type(hookfunction)=="function",getconnections=type(getconnections)=="function",
        writefile=type(writefile)=="function",appendfile=type(appendfile)=="function",readfile=type(readfile)=="function",isfile=type(isfile)=="function"}
    local ok,n,v=pcall(function()
        if type(identifyexecutor)=="function" then return identifyexecutor() end
        if type(getexecutorname)=="function" then return getexecutorname() end
        return nil
    end)
    if ok and n then env.executor=tostring(n):sub(1,40);env.executorVersion=v and tostring(v):sub(1,30) or nil end
    return env
end
function M.captureReport()
    local sp=capture.spill.stats()
    local cp={}
    for k,v in pairs(capture) do if type(v)~="table" then cp[k]=v end end
    return {capture=cp,spill=sp,verify=M.verifyState,hook=comm.hook,directHook=comm.directHook,commStatus=comm.status,
        comm={rawCalls=#comm.rawCalls,rawCap=COMM_MAX_RAW,rawDropped=comm.rawDropped,rawIncoming=#comm.rawIncoming,rawInDropped=comm.rawInDropped,unobserved=comm.unobserved,dropped=comm.dropped,pendingObs=comm.pendingObs,events=#comm.events},
        modlog={status=modlog.status,calls=#modlog.calls,dropped=modlog.dropped,noisySkipped=modlog.noisySkipped},env=M.compatEnv()}
end
-- Verified Recording (V10.11): cho hang doi ghi het, doc lai tep, doi chieu, roi ghep du lieu dia vao phan tich
M.verifyState={status="NOT_RUN"}
function M.verifyRecording(yield)
    local sp=capture.spill
    local st=sp.stats()
    local seqNow=capture.seq
    local recs,chk,whyNot
    if type(readfile)=="function" and type(isfile)=="function" and st.file then
        local raw,err=RUM.Storage.read(st.file,48*1024*1024)
        if raw then recs,chk=RUM.Spill.inspect(raw,RUM.Util.jdec,yield) else whyNot=tostring(err) end
    else whyNot="readfile_unavailable" end
    local v=RUM.Spill.verdict(st,chk,seqNow)
    if whyNot then
        for _,r in ipairs(v.reasons) do if r.code=="cannot_read_back" then r.detail=r.detail.." ("..whyNot..")" end end
    end
    v.checkedAtClock=os.clock()
    M.verifyState=v
    return v,recs
end
function M.finishRecording(yield,ramCalls)
    local sp=capture.spill
    local t0=os.clock()
    while not closed and os.clock()-t0<15 do
        pcall(sp.flush,10)
        if sp.pending()<=0 or sp.disabledReason then break end
        if yield then yield() else task.wait(0.1) end
    end
    local v,recs=M.verifyRecording(yield)
    RUM.Intel.diskLast=nil
    RUM.Intel.diskRecs=nil
    if recs then
        local okM,m=pcall(RUM.Intel.diskMerge,ramCalls or {},recs,{ramIncoming=comm.rawIncoming})
        if okM and type(m)=="table" then RUM.Intel.diskLast=m;RUM.Intel.diskRecs=recs;v.disk=m.stats end
    end
    return v
end
function M.start()
    comm.startedAt=os.clock()
    pcall(RUM.V11.begin,M.sessionId)
    pcall(M.startModuleHook)
    pcall(M.spillInit)
    pcall(RUM.V11.loadFuzzAllow)
    pcall(function()
        local last=os.clock()
        on(game:GetService("RunService").Heartbeat,function()
            local now=os.clock();local dt=now-last;last=now
            capture.frames=capture.frames+1;capture.frameSum=capture.frameSum+dt
            if dt>capture.frameMax then capture.frameMax=dt end
            if dt>0.05 then capture.framesOver50=capture.framesOver50+1 end
            if dt>0.1 then capture.framesOver100=capture.framesOver100+1 end
        end)
    end)
    connections[#connections+1]={Disconnect=function() for _=1,20 do pcall(capture.spill.flush,3) end pcall(RUM.V11.finish) end}
    task.spawn(function()
        while not closed do
            task.wait(1.5)
            pcall(capture.spill.flush,3)
        end
    end)
    if type(hookmetamethod)~="function" or type(getnamecallmethod)~="function" then
        comm.hook="unavailable: executor khong co hookmetamethod/getnamecallmethod (chi ghi server->client OnClientEvent)"
    else
        local wrap=newcclosure or function(f) return f end
        local oldNC
        local ncThreads=setmetatable({},{__mode="k"})
        local ok,err=pcall(function()
            oldNC=hookmetamethod(game,"__namecall",wrap(function(self,...)
                local method=getnamecallmethod()
                capture.namecallSeen=capture.namecallSeen+1
                local isOut=alive() and (method=="FireServer" or method=="InvokeServer")
                local own=false
                if isOut and checkcaller and checkcaller() then own=true;capture.skipChecker=capture.skipChecker+1 end
                if isOut and not own then
                    local okc,cn=pcall(function() return self.ClassName end)
                    if okc and (cn=="RemoteEvent" or cn=="RemoteFunction" or cn=="UnreliableRemoteEvent") then
                        capture.hookEntered=capture.hookEntered+1
                        local caller=captureCaller()
                        local snapA=snapArgs(table.pack(...))
                        if setnamecallmethod then setnamecallmethod(method) end
                        local co=coroutine.running()
                        if method=="InvokeServer" then
                            ncThreads[co]=true
                            local t0=os.clock()
                            local res=table.pack(oldNC(self,...))
                            local dur=os.clock()-t0
                            ncThreads[co]=nil
                            task.defer(M.safeOut,self,cn,method,snapA,snapArgs(res),caller,"namecall",dur)
                            return table.unpack(res,1,res.n)
                        end
                        task.defer(M.safeOut,self,cn,method,snapA,nil,caller,"namecall")
                        if setnamecallmethod then setnamecallmethod(method) end
                        ncThreads[co]=true
                        local res=table.pack(oldNC(self,...))
                        ncThreads[co]=nil
                        return table.unpack(res,1,res.n)
                    end
                end
                return oldNC(self,...)
            end))
        end)
        comm.hook=ok and "hookmetamethod (quan sat thu dong, khong gui lai)" or ("hook loi: "..tostring(err))
        if ok then
            -- tham do: 1 namecall vo hai; neu bo dem khong tang thi hook khong chay that
            local before=capture.namecallSeen
            pcall(function() return game:GetService("Players") end)
            capture.hookVerified=capture.namecallSeen>before
            -- Ghi nhan Remote goc (V10.12): hook them chinh ham FireServer/InvokeServer de bat loi goi truc tiep remote.FireServer(remote,...) / ham da tach
            comm.directHook="unavailable: thieu hookfunction"
            if RUM.V11.enabled==false then
                comm.directHook="disabled: chế độ tương thích V10.9 ("..tostring(RUM.V11.compatReason or RUM.V11.rolledBack)..")"
            elseif type(hookfunction)=="function" then
                local okN,nOk,nFail=true,0,0
                local function hookDirect(cn,method)
                    local okI,inst=pcall(Instance.new,cn)
                    if not okI or typeof(inst)~="Instance" then nFail=nFail+1;return end
                    local okF,fn=pcall(function() return inst[method] end)
                    pcall(function() inst:Destroy() end)
                    if not okF or type(fn)~="function" then nFail=nFail+1;return end
                    local old
                    local okH=pcall(function()
                        old=hookfunction(fn,wrap(function(self,...)
                            if alive() and RUM.V11.enabled~=false and not ncThreads[coroutine.running()] then
                                local own=checkcaller and checkcaller()
                                local okc,c2=pcall(function() return typeof(self)=="Instance" and self.ClassName or nil end)
                                if not own and okc and c2==cn then
                                    capture.hookEntered=capture.hookEntered+1
                                    capture.directEntered=capture.directEntered+1
                                    local caller=captureCaller()
                                    local snapA=snapArgs(table.pack(...))
                                    if method=="InvokeServer" then
                                        local t0=os.clock()
                                        local res=table.pack(old(self,...))
                                        local dur=os.clock()-t0
                                        task.defer(M.safeOut,self,cn,method,snapA,snapArgs(res),caller,"direct",dur)
                                        return table.unpack(res,1,res.n)
                                    end
                                    task.defer(M.safeOut,self,cn,method,snapA,nil,caller,"direct")
                                end
                            elseif ncThreads[coroutine.running()] then
                                capture.directSkippedDup=capture.directSkippedDup+1
                            end
                            return old(self,...)
                        end))
                    end)
                    if okH and old then nOk=nOk+1 else nFail=nFail+1 end
                end
                hookDirect("RemoteEvent","FireServer")
                hookDirect("RemoteFunction","InvokeServer")
                hookDirect("UnreliableRemoteEvent","FireServer")
                comm.directHook=nOk>0 and ("hookfunction: %d/%d ham FireServer/InvokeServer (goi truc tiep; chong ghi trung voi namecall)"):format(nOk,nOk+nFail) or "hookfunction loi: khong hook duoc ham nao"
            end
        end
    end
    -- Tests run manually; startup is not a regression pass.
    task.delay(3,function()
        if closed then return end
        local V=RUM.V11
        V.regression=V.regression or {status="NOT_RUN",reason="manual_selftest_only"}
        if V.enabled then V.write("startup_ready",nil) end
    end)
    task.spawn(function()
        for _,name in ipairs(rootNames) do
            local root=game:FindFirstChild(name)
            if root then
                pcall(function() on(root.DescendantAdded,function(i) if REMOTE_CLASS[i.ClassName] then M.attach(i) end end) end)
                local okD,items=pcall(function() return root:GetDescendants() end)
                if okD then
                    for i,v in ipairs(items) do
                        if closed then return end
                        if REMOTE_CLASS[v.ClassName] then M.attach(v) end
                        if i%3000==0 then task.wait() end
                    end
                end
            end
        end
    end)
    local pg=LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then
        pcall(function()
            on(pg.DescendantAdded,function(d) if d:IsA("TextLabel") or d:IsA("TextButton") then watchLabel(d) end end)
        end)
        task.spawn(function()
            for i,d in ipairs(pg:GetDescendants()) do
                if closed then return end
                if d:IsA("TextLabel") or d:IsA("TextButton") then watchLabel(d) end
                if i%2000==0 then task.wait() end
            end
        end)
    end
    -- loai bo gia tri doi lien tuc (timer...) khoi so sanh truoc/sau
    task.spawn(function()
        local prev=M.snapshot()
        while alive() do
            task.wait(1)
            local cur=M.snapshot()
            if M.tickHook then pcall(M.tickHook,cur,prev,os.clock()) end
            for k,v in pairs(cur) do
                local h=changeHist[k] or ""
                if type(v)=="number" and prev[k]~=v then pcall(recordSeries,k,v,prev[k]) end
                h=h..((prev[k]~=v) and "1" or "0")
                if #h>6 then h=h:sub(-6) end
                changeHist[k]=h
            end
            prev=cur
        end
    end)
end

-- ======================= LOP 1: SOURCE & LOGIC =======================
local GAME_WORDS={"cost","price","coin","cash","gold","money","gem","level","xp","exp","cooldown","damage","health","hp","stamina","energy","strength","power","rank","rebirth","unlock","require","max","min","inventory","slot","amount","count","speed","range","distance","chance","luck","reward","drop","crit","multiplier","boost","duration","delay"}
local function hasGameWord(l)
    l=l:lower()
    for _,w in ipairs(GAME_WORDS) do if l:find(w,1,true) then return w end end
    return nil
end
local function trim(s) return (s:gsub("^%s+",""):gsub("%s+$","")) end
local PLATFORM_MARKERS={".PlayerScripts.PlayerModule",".PlayerScriptsLoader",".RbxCharacterSounds",".ChatScript",".BubbleChat",".PlayerScripts.ControlScript"}
local function isPlatformPath(p)
    for _,m in ipairs(PLATFORM_MARKERS) do if p:find(m,1,true) then return true end end
    return false
end
local function remoteNameOf(expr)
    return expr:match("[\"']([%w_ %-]+)[\"']%]?$") or expr:match("([%w_]+)$") or expr
end
-- V8.2: tokenizer Luau toi thieu (bo qua chuoi/comment) -> function index + vi tri FireServer/InvokeServer.
-- Khong phai parser day du: khong dung AST, khong xu ly moi cu phap; loi tra ve lexError.
local EXPR_PREV={["="]=true,["("]=true,[","]=true,["{"]=true,["["]=true,["return"]=true,["and"]=true,["or"]=true,["not"]=true,[".."]=true,["+"]=true,["-"]=true,["*"]=true,["/"]=true,["<"]=true,[">"]=true,["~"]=true}
local function lexIndex(src)
    local fns,calls,stack,hist={}, {}, {}, {}
    local line,i,n=1,1,#src
    local loopPending=false
    local function push(t)
        hist[#hist+1]=t
        if #hist>14 then table.remove(hist,1) end
    end
    local function curFn()
        for k=#stack,1,-1 do if stack[k].fn then return stack[k].fn end end
        return nil
    end
    local function accept(t,nextTok)
        if t:match("^[%a_]") then return nextTok==nil or nextTok=="." or nextTok=="[" end
        if t=="." then return nextTok~=nil and nextTok:match("^[%a_]")~=nil end
        if t=="]" then return nextTok==nil or nextTok=="." end
        if t:sub(1,1)=="'" then return nextTok=="]" end
        if t=="[" then return nextTok~=nil and (nextTok:sub(1,1)=="'" or nextTok:match("^[%a_]")~=nil) end
        return false
    end
    local function exprBack()
        local parts={}
        local k=#hist-1
        while k>=1 and #parts<10 do
            local t=hist[k]
            if accept(t,parts[1]) then table.insert(parts,1,t);k=k-1 else break end
        end
        return table.concat(parts)
    end
    while i<=n do
        local c=src:sub(i,i)
        if c=="\n" then line=line+1;i=i+1
        elseif c==" " or c=="\t" or c=="\r" then i=i+1
        elseif c=="-" and src:sub(i+1,i+1)=="-" then
            local lb=src:match("^%-%-%[(=*)%[",i)
            if lb then
                local close="]"..lb.."]"
                local j=src:find(close,i,true)
                local stop=j and (j+#close-1) or n
                local _,nl=src:sub(i,stop):gsub("\n","")
                line=line+nl;i=stop+1
            else
                local j=src:find("\n",i,true)
                i=j or (n+1)
            end
        elseif c=='"' or c=="'" or c=="`" then
            local j=i+1
            while j<=n do
                local d=src:sub(j,j)
                if d=="\\" then j=j+2
                elseif d==c then break
                else
                    if d=="\n" then line=line+1 end
                    j=j+1
                end
            end
            push("'"..src:sub(i+1,math.min(j-1,i+40)))
            i=j+1
        elseif c=="[" and src:match("^%[=*%[",i) then
            local eq=src:match("^%[(=*)%[",i)
            local close="]"..eq.."]"
            local j=src:find(close,i,true)
            local stop=j and (j+#close-1) or n
            local _,nl=src:sub(i,stop):gsub("\n","")
            line=line+nl;i=stop+1
            push("'[[")
        elseif c:match("[%a_]") then
            local w=src:match("^[%w_]+",i)
            i=i+#w
            if w=="function" then
                local name=src:match("^%s*([%w_%.:]+)%s*%(",i)
                if not name then
                    local p1,p2=hist[#hist],hist[#hist-1]
                    if p1=="=" and p2 and p2:match("^[%a_]") then name=p2
                    elseif p1=="(" and p2 and p2:match("^[%a_]") then name=p2.."(callback)"
                    else name="anonymous" end
                end
                local fn={name=name,line=line}
                if #fns<80 then fns[#fns+1]=fn end
                stack[#stack+1]={fn=fn}
            elseif w=="if" then
                if not EXPR_PREV[hist[#hist] or ""] then stack[#stack+1]={} end
            elseif w=="for" or w=="while" then
                stack[#stack+1]={}
                loopPending=true
            elseif w=="do" then
                if loopPending then loopPending=false else stack[#stack+1]={} end
            elseif w=="repeat" then
                stack[#stack+1]={}
            elseif w=="until" then
                stack[#stack]=nil
            elseif w=="end" then
                local top=stack[#stack]
                stack[#stack]=nil
                if top and top.fn then top.fn.endLine=line end
            elseif (w=="FireServer" or w=="InvokeServer") and hist[#hist]==":" then
                if #calls<60 then
                    local f=curFn()
                    calls[#calls+1]={method=w,expr=exprBack():sub(1,80),line=line,fn=f and f.name or "(top-level)"}
                end
            end
            push(w)
        elseif c:match("%d") then
            local w=src:match("^[%w%.]+",i)
            i=i+#w
            push("0")
        else
            push(c)
            i=i+1
        end
    end
    local unclosed=#stack
    return {functions=fns,remoteCalls=calls,unbalancedBlocks=unclosed}
end
-- V8.4: bo comment (-- va --[[ ]]) truoc khi quet theo mau; giu nguyen chuoi va so dong.
local function stripComments(src)
    local out,i,n,pos={}, 1,#src,1
    while i<=n do
        local j=src:find("[%-\"'`%[]",i)
        if not j then break end
        i=j
        local c=src:sub(i,i)
        if c=="-" and src:sub(i+1,i+1)=="-" then
            out[#out+1]=src:sub(pos,i-1)
            local lb=src:match("^%-%-%[(=*)%[",i)
            local stop
            if lb then
                local close="]"..lb.."]"
                local k=src:find(close,i,true)
                stop=k and (k+#close-1) or n
                out[#out+1]=(src:sub(i,stop):gsub("[^\n]"," "))
            else
                local k=src:find("\n",i,true)
                stop=(k or (n+1))-1
            end
            i=stop+1;pos=i
        elseif c=='"' or c=="'" or c=="`" then
            local k=i+1
            while k<=n do
                local d=src:sub(k,k)
                if d=="\\" then k=k+2
                elseif d==c or (d=="\n" and c~="`") then break
                else k=k+1 end
            end
            i=k+1
        elseif c=="[" and src:match("^%[=*%[",i) then
            local eq=src:match("^%[(=*)%[",i)
            local close="]"..eq.."]"
            local k=src:find(close,i,true)
            i=k and (k+#close) or (n+1)
        else
            i=i+1
        end
    end
    out[#out+1]=src:sub(pos)
    return table.concat(out)
end
-- V8.7: bo phan tich bang cau hinh (ModuleScript) + xem truoc tham so tai cho goi Remote.
local function argsLiteralOnly(a)
    local t=a
    t=t:gsub('"[^"]*"','');t=t:gsub("'[^']*'","")
    t=t:gsub("[%d%.%-]+","");t=t:gsub("true","");t=t:gsub("false","");t=t:gsub("nil","")
    t=t:gsub("[%s,]","")
    return t==""
end
local CFG_MAX_NODES=300
local function cfgSkipExpr(s,i,n)
    local depth=0
    while i<=n do
        local c=s:sub(i,i)
        if c=='"' or c=="'" then
            local j=i+1
            while j<=n do
                local d=s:sub(j,j)
                if d=="\\" then j=j+2 elseif d==c then break else j=j+1 end
            end
            i=j+1
        elseif c=="(" or c=="[" or c=="{" then depth=depth+1;i=i+1
        elseif c==")" or c=="]" then depth=depth-1;i=i+1
        elseif c=="}" then
            if depth<=0 then return i end
            depth=depth-1;i=i+1
        elseif (c=="," or c==";") and depth<=0 then return i
        else i=i+1 end
    end
    return i
end
local cfgParseTable
local function cfgParseValue(s,i,n,depth,budget)
    i=s:find("%S",i) or (n+1)
    local c=s:sub(i,i)
    if c=="{" then
        if depth>=4 then return {_skipped=true},cfgSkipExpr(s,i+1,n)+1 end
        return cfgParseTable(s,i,n,depth,budget)
    end
    local num=s:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*",i)
    if num and #num>0 and s:match("^%s*[,;}]",i+#num) then return tonumber(num) or {_expr=num},i+#num end
    local str=s:match('^"([^"\\\n]*)"',i) or s:match("^'([^'\\\n]*)'",i)
    if str then
        local after=i+#str+2
        if s:match("^%s*[,;}]",after) then return str:sub(1,40),after end
    end
    local b=s:match("^(true)%f[%W]",i) or s:match("^(false)%f[%W]",i)
    if b and s:match("^%s*[,;}]",i+#b) then return b=="true",i+#b end
    local j=cfgSkipExpr(s,i,n)
    return {_expr=s:sub(i,j-1):sub(1,40)},j
end
cfgParseTable=function(s,i,n,depth,budget)
    i=i+1
    local out,pos={}, 0
    while i<=n do
        i=s:find("%S",i) or (n+1)
        local c=s:sub(i,i)
        if c=="}" then return out,i+1 end
        if c=="," or c==";" then
            i=i+1
        else
            budget.n=budget.n+1
            if budget.n>CFG_MAX_NODES then budget.cut=true;return out,cfgSkipExpr(s,i,n)+1 end
            local key
            local b1,e1,k1=s:find('^%[%s*["\']([^"\']+)["\']%s*%]%s*=',i)
            if b1 then
                key=k1;i=e1+1
            else
                local b2,e2,k2=s:find("^([%a_][%w_]*)%s*=[^=]",i)
                if b2 then key=k2;i=e2 end
            end
            local val
            val,i=cfgParseValue(s,i,n,depth+1,budget)
            if key==nil then pos=pos+1;key=tostring(pos) end
            out[key]=val
        end
    end
    return out,i
end
local function cfgFlatten(t,prefix,out,depth)
    local keys={}
    for k in pairs(t) do keys[#keys+1]=k end
    table.sort(keys)
    for _,k in ipairs(keys) do
        local v=t[k]
        local path=prefix=="" and k or (prefix.."."..k)
        local tv=type(v)
        if tv=="number" or tv=="boolean" or tv=="string" then
            if #out<120 then out[#out+1]={path=path,value=v,gameplay=(hasGameWord(path) and true) or nil} end
        elseif tv=="table" and not v._expr and not v._skipped and depth<4 then
            cfgFlatten(v,path,out,depth+1)
        end
    end
end
local function extractConfig(scan)
    local n=#scan
    local found,seen={}, {}
    local function try(openPos,name)
        if #found>=6 or seen[name] then return end
        local budget={n=0}
        local okP,t=pcall(cfgParseTable,scan,openPos,n,0,budget)
        if not okP or type(t)~="table" then return end
        local leaves={}
        cfgFlatten(t,"",leaves,0)
        if #leaves==0 then return end
        table.sort(leaves,function(a,b)
            if (a.gameplay==true)~=(b.gameplay==true) then return a.gameplay==true end
            return a.path<b.path
        end)
        while #leaves>40 do leaves[#leaves]=nil end
        seen[name]=true
        found[#found+1]={name=name,leaves=leaves,truncated=budget.cut or nil}
    end
    local p=1
    while #found<6 do
        local a,b=scan:find("%f[%w_]return%s*{",p)
        if not a then break end
        try(b,"(return)")
        p=b+1
    end
    p=1
    while #found<6 do
        local a,b,nm=scan:find("local%s+([%w_]+)%s*=%s*{",p)
        if not a then break end
        if a==1 or scan:sub(a-1,a-1)=="\n" then try(b,nm) end
        p=b+1
    end
    return found
end
local function analyzeSource(src,isModule)
    local A={lines=0,requires={},remotes={},attributes={reads={},writes={}},conditions={},formulas={},constants={},timing={},cooldownPatterns={},uiHandlers=0,capped={}}
    local reqSeen,remSeen,attrSeen,tSeen={}, {}, {}, {}
    local n=0
    local okS,clean=pcall(stripComments,src)
    local commentsStripped=okS and type(clean)=="string"
    local scan=commentsStripped and clean or src
    A.commentsStripped=commentsStripped
    local function capHit(k) A.capped[k]=(A.capped[k] or 0)+1 end
    local function addRemote(expr,method,line,argsRaw,closed)
        expr=trim(expr):sub(1,80)
        local key=method.."|"..expr
        local e=remSeen[key]
        if e then e.count=e.count+1;return end
        if #A.remotes>=15 then capHit("remotes");return end
        local pv,lit
        if argsRaw and closed==")" and not argsRaw:find("%(") then
            pv=trim(argsRaw):sub(1,80)
            if #pv==0 then pv=nil else lit=argsLiteralOnly(pv) end
        end
        e={expr=expr,name=remoteNameOf(expr),method=method,count=1,line=line,argsPreview=pv,argsLiteral=lit}
        remSeen[key]=e
        A.remotes[#A.remotes+1]=e
    end
    local scanLines={}
    for line in (scan.."\n"):gmatch("(.-)\n") do
        scanLines[#scanLines+1]=line
        if #scanLines>=6000 then break end
    end
    do
        local _,nlc=scan:gsub("\n","")
        if nlc+1>#scanLines then A.linesTruncated=true end
    end
    for idx=1,#scanLines do
        n=idx
        local line=scanLines[idx]
        local code=commentsStripped and line or (line:gsub("%-%-.*$",""))
        local tc=trim(code)
        if #tc>0 then
            for expr in tc:gmatch("require%s*%(([^%)]+)%)") do
                expr=trim(expr):sub(1,100)
                if not reqSeen[expr] and #A.requires<15 then reqSeen[expr]=true;A.requires[#A.requires+1]=expr end
            end
            for expr,ar,cl in tc:gmatch("([%w_%.%[%]\"']+):FireServer%s*%(([^%)]*)(%)?)") do addRemote(expr,"FireServer",n,ar,cl) end
            for expr,ar,cl in tc:gmatch("([%w_%.%[%]\"']+):InvokeServer%s*%(([^%)]*)(%)?)") do addRemote(expr,"InvokeServer",n,ar,cl) end
            for expr in tc:gmatch("([%w_%.%[%]\"']+)%.OnClientEvent") do addRemote(expr,"OnClientEvent",n) end
            for expr in tc:gmatch("([%w_%.%[%]\"']+)%.OnClientInvoke") do addRemote(expr,"OnClientInvoke",n) end
            for nm in tc:gmatch("GetAttribute%s*%(%s*[\"']([^\"']+)[\"']") do
                if not attrSeen["r|"..nm] and #A.attributes.reads<12 then attrSeen["r|"..nm]=true;A.attributes.reads[#A.attributes.reads+1]=nm end
            end
            for nm in tc:gmatch("SetAttribute%s*%(%s*[\"']([^\"']+)[\"']") do
                if not attrSeen["w|"..nm] and #A.attributes.writes<12 then attrSeen["w|"..nm]=true;A.attributes.writes[#A.attributes.writes+1]=nm end
            end
            local cond=tc:match("^if%s+(.-)%s+then") or tc:match("^elseif%s+(.-)%s+then") or tc:match("^while%s+(.-)%s+do")
            if not cond and (tc:find("^if%s") or tc:find("^elseif%s")) and not tc:find("%f[%w]then%f[%W]") then
                local joined=tc
                for k=1,3 do
                    local nx=scanLines[idx+k]
                    if not nx then break end
                    joined=joined.." "..trim(nx)
                    local c2=joined:match("^if%s+(.-)%s+then") or joined:match("^elseif%s+(.-)%s+then")
                    if c2 then cond=c2;break end
                end
            end
            if cond then
                if cond:find("[<>=~]") then
                    local w=hasGameWord(cond)
                    if w then
                        if #A.conditions<12 then A.conditions[#A.conditions+1]={line=n,text=cond:sub(1,160),keyword=w} else capHit("conditions") end
                    end
                end
            elseif (tc:find("=",1,true) or tc:find("^return")) and not tc:find("^for ") then
                if tc:find("[%w_%)%]]%s*[%*%^/]%s*[%w_%(]") then
                    local w=hasGameWord(tc)
                    if w then
                        if #A.formulas<12 then A.formulas[#A.formulas+1]={line=n,text=tc:sub(1,160),keyword=w} else capHit("formulas") end
                    end
                end
            end
            local cn,cv=tc:match("^local%s+([%w_]+)%s*=%s*(%-?%d[%d%.]*)%s*$")
            if not cn then cn,cv=tc:match("^%[?[\"']?([%w_]+)[\"']?%]?%s*=%s*(%-?%d[%d%.]*)%s*,?%s*$") end
            if cn and hasGameWord(cn) then
                if #A.constants<20 then A.constants[#A.constants+1]={line=n,name=cn,value=tonumber(cv) or cv} else capHit("constants") end
            end
            for w in tc:gmatch("wait%s*%(%s*([%d%.]+)%s*%)") do
                if not tSeen[w] and #A.timing<10 then tSeen[w]=true;A.timing[#A.timing+1]=tonumber(w) or w end
            end
            if #A.cooldownPatterns<6 and (tc:find("tick%(%)") or tc:find("os%.clock%(%)") or tc:find("os%.time%(%)")) and (tc:find("%-") or tc:find(">=") or tc:find("<")) then
                A.cooldownPatterns[#A.cooldownPatterns+1]={line=n,text=tc:sub(1,140)}
            end
            if tc:find("MouseButton1Click:Connect",1,true) or tc:find("Activated:Connect",1,true) or tc:find("Triggered:Connect",1,true) then
                A.uiHandlers=A.uiHandlers+1
            end
        end
    end
    A.lines=n
    local okL,lx=pcall(lexIndex,src:sub(1,60000))
    if okL and type(lx)=="table" then
        A.functions=lx.functions;A.remoteCalls=lx.remoteCalls;A.unbalancedBlocks=lx.unbalancedBlocks
        if #src>60000 then A.lexTruncated=true end
        if #A.functions>=80 then A.capped.functions=true end
        if #A.remoteCalls>=60 then A.capped.remoteCalls=true end
    else
        A.functions={};A.remoteCalls={};A.lexError=tostring(lx):sub(1,120)
    end
    if isModule then
        local okC,cfg=pcall(extractConfig,scan)
        if okC and type(cfg)=="table" and #cfg>0 then A.configTables=cfg end
    end
    return A
end
local function readSource(inst,timeout)
    if type(decompile)~="function" then
        local ok,s=pcall(function() return inst.Source end)
        if ok and type(s)=="string" and #s>0 then return "ok",s end
        return "decompile_unavailable"
    end
    local done,res,err=false,nil,nil
    local th=task.spawn(function()
        local ok,r=pcall(decompile,inst)
        if ok then res=r else err=r end
        done=true
    end)
    local t=os.clock()
    while not done and os.clock()-t<timeout do task.wait() end
    if not done then pcall(task.cancel,th);return "timeout" end
    if err then return "error:"..tostring(err):sub(1,100) end
    if type(res)~="string" or #res==0 then return "empty" end
    return "ok",res
end

function M.collect(inst,record,scriptRefs,remoteRefs)
    local cn=record.className
    if cn=="LocalScript" or cn=="ModuleScript" or cn=="Script" then
        local clientCtx=false
        if cn=="Script" then pcall(function() clientCtx=(inst.RunContext==Enum.RunContext.Client) end) end
        scriptRefs[#scriptRefs+1]={inst=inst,id=record.instanceId,path=record.path,className=cn,clientCtx=clientCtx}
    elseif REMOTE_CLASS[cn] then
        remoteRefs[#remoteRefs+1]={inst=inst,path=record.path,className=cn}
        M.attach(inst)
    end
end

function M.startSource(refs)
    local job={finished=false,done=0,total=0,result=nil,texts={}}
    task.spawn(function()
        local ok,err=xpcall(function()
            local res={status="running",decompile=type(decompile)=="function",clientScripts=0,serverScriptsSkipped=0,platformScriptsSkipped=0,
                analyzed=0,failed=0,timeouts=0,empty=0,scripts={},mode=M.sourceMode,
                stats={conditions=0,formulas=0,constants=0,remoteRefs=0,requires=0,attributesRead=0,attributesWritten=0,uiHandlers=0},
                remoteUsage={},requireEdges={},bytes=0,textsStored=0,truncatedByCap=0,
                note="Chi script phia client doc duoc (LocalScript, ModuleScript, Script RunContext=Client). Script server khong replicate xuong client. Dieu kien/cong thuc/hang so la trich xuat theo mau chu (heuristic), co the thieu hoac nhieu; khong chung minh logic server."}
            local list={}
            for _,r in ipairs(refs) do
                if isPlatformPath(r.path) then res.platformScriptsSkipped=res.platformScriptsSkipped+1
                elseif r.className=="Script" and not r.clientCtx then res.serverScriptsSkipped=res.serverScriptsSkipped+1
                else list[#list+1]=r end
            end
            table.sort(list,function(a,b)
                local pa=(a.className=="LocalScript") and 0 or 1
                local pb=(b.className=="LocalScript") and 0 or 1
                if pa~=pb then return pa<pb end
                return a.path<b.path
            end)
            res.clientScripts=#list
            if M.skipKnown then
                local rest={}
                for _,r in ipairs(list) do
                    if M.skipKnown[r.path.."|"..r.className] then res.skippedKnown=(res.skippedKnown or 0)+1 else rest[#rest+1]=r end
                end
                if #rest>0 then list=rest end
                if res.skippedKnown then res.incrementalNote="Bo qua "..res.skippedKnown.." script da doc OK o lan truoc (xem Master 03_SOURCE); lan quet nay chi doc phan con lai." end
            end
            job.total=math.min(#list,M.MAX_SCRIPTS)
            local started=os.clock()
            local totalChars=0
            if not res.decompile then
                local ok1,s=pcall(function() return list[1] and list[1].inst.Source end)
                if not (ok1 and type(s)=="string" and #s>0) then
                    res.status="decompile_unavailable"
                    job.total=0
                end
            end
            for i=1,job.total do
                if closed then break end
                if os.clock()-started>M.TIME_BUDGET then res.status="partial_time_budget";break end
                local r=list[i]
                local st,src=readSource(r.inst,M.TIMEOUT)
                local entry={id=r.id,path=r.path,className=r.className,status=st}
                if st=="ok" and type(src)=="string" then
                    res.analyzed=res.analyzed+1
                    res.bytes=res.bytes+#src
                    local okA,an=pcall(analyzeSource,src,r.className=="ModuleScript")
                    if okA then
                        entry.bytes=#src;entry.lines=an.lines
                        if #an.requires>0 then entry.requires=an.requires end
                        if #an.remotes>0 then entry.remotes=an.remotes end
                        if #an.attributes.reads>0 or #an.attributes.writes>0 then entry.attributes=an.attributes end
                        if #an.conditions>0 then entry.conditions=an.conditions end
                        if #an.formulas>0 then entry.formulas=an.formulas end
                        if #an.constants>0 then entry.constants=an.constants end
                        if #an.timing>0 then entry.timing=an.timing end
                        if #an.cooldownPatterns>0 then entry.cooldownPatterns=an.cooldownPatterns end
                        if an.uiHandlers>0 then entry.uiHandlers=an.uiHandlers end
                        if #an.functions>0 then entry.functions=an.functions end
                        if #an.remoteCalls>0 then entry.remoteCalls=an.remoteCalls end
                        if an.lexError then entry.lexError=an.lexError end
                        if next(an.capped) then entry.capsHit=an.capped end
                        if an.linesTruncated then entry.linesTruncated=true end
                        if an.commentsStripped==false then entry.commentStripFallback=true end
                        if an.configTables then
                            local lc=0
                            for _,t in ipairs(an.configTables) do lc=lc+#t.leaves end
                            if (res.configLeaves or 0)+lc<=1500 then
                                entry.configTables=an.configTables
                                res.configLeaves=(res.configLeaves or 0)+lc
                            else
                                res.configCapped=true
                            end
                        end
                        if an.lexTruncated then entry.lexTruncated=true end
                        if (an.unbalancedBlocks or 0)~=0 then entry.unbalancedBlocks=an.unbalancedBlocks end
                        local s=res.stats
                        s.conditions=s.conditions+#an.conditions;s.formulas=s.formulas+#an.formulas
                        s.constants=s.constants+#an.constants;s.remoteRefs=s.remoteRefs+#an.remotes
                        s.requires=s.requires+#an.requires;s.attributesRead=s.attributesRead+#an.attributes.reads
                        s.attributesWritten=s.attributesWritten+#an.attributes.writes;s.uiHandlers=s.uiHandlers+an.uiHandlers
                        for _,rm in ipairs(an.remotes) do
                            local u=res.remoteUsage[rm.name]
                            if not u then
                                local c=0
                                for _ in pairs(res.remoteUsage) do c=c+1 end
                                if c<600 then u={scripts={},methods={}};res.remoteUsage[rm.name]=u end
                            end
                            if u then
                                if #u.scripts<10 then
                                    local dup=false
                                    for _,p in ipairs(u.scripts) do if p==r.path then dup=true end end
                                    if not dup then u.scripts[#u.scripts+1]=r.path end
                                end
                                u.methods[rm.method]=(u.methods[rm.method] or 0)+rm.count
                            end
                        end
                        for _,expr in ipairs(an.requires) do
                            if #res.requireEdges<800 then res.requireEdges[#res.requireEdges+1]={from=r.path,to=expr} end
                        end
                    end
                    if M.sourceMode=="full" then
                        if totalChars<M.MAX_TOTAL then
                            local text=src
                            local truncated=false
                            if #text>M.MAX_PER then text=text:sub(1,M.MAX_PER);truncated=true;res.truncatedByCap=res.truncatedByCap+1 end
                            totalChars=totalChars+#text
                            job.texts[#job.texts+1]={id=r.id,path=r.path,className=r.className,chars=#text,truncated=truncated,text=text}
                            res.textsStored=res.textsStored+1
                        end
                    end
                elseif st=="timeout" then res.timeouts=res.timeouts+1;res.failed=res.failed+1
                else
                    if st=="empty" then res.empty=res.empty+1 end
                    res.failed=res.failed+1
                end
                res.scripts[#res.scripts+1]=entry
                job.done=i
                task.wait()
            end
            if res.status=="running" then
                if #list>job.total then res.status="partial_script_cap"
                elseif not res.decompile then res.status="source_property_only"
                else res.status="complete" end
            end
            res.durationSeconds=roundTo(os.clock()-started,1)
            job.result=res
        end,function(e) return tostring(e) end)
        if not ok then
            job.result=job.result or {status="failed",error=tostring(err):sub(1,300),analyzed=0,clientScripts=0,scripts={},stats={},remoteUsage={}}
        end
        job.finished=true
    end)
    return job
end

-- ======================= REMOTE INVENTORY =======================
function M.inventoryBase(remoteRefs)
    local base={}
    for i,r in ipairs(remoteRefs) do
        if i>2000 then break end
        local parent=""
        pcall(function() parent=r.inst.Parent and safePath(r.inst.Parent) or "" end)
        base[#base+1]={remoteId=M.remoteIdOf(r.inst),path=r.path,name=r.inst.Name,className=r.className,parent=parent,connections=M.connCount(r.inst),localOnly=(r.className=="BindableEvent" or r.className=="BindableFunction")}
    end
    return base
end
function M.buildInventory(base,sourceResult)
    local usage=sourceResult and sourceResult.remoteUsage or {}
    local items,byClass,byFolder={}, {}, {}
    local observed,notObserved,withHandlers,referenced=0,0,0,0
    local nameCount,ambiguousNames={},0
    for _,b in ipairs(base) do nameCount[b.name]=(nameCount[b.name] or 0)+1 end
    for _,b in ipairs(base) do
        local r=comm.remotes[b.remoteId]
        local direction="not_observed"
        if r then
            if r.out>0 and r.inn>0 then direction="both"
            elseif r.out>0 then direction="client_to_server"
            elseif r.inn>0 then direction="server_to_client" end
        end
        if direction~="not_observed" then observed=observed+1 else notObserved=notObserved+1 end
        if (b.connections or 0)>0 then withHandlers=withHandlers+1 end
        local u=usage[b.name]
        local ambiguous=(nameCount[b.name] or 0)>1
        if ambiguous then ambiguousNames=ambiguousNames+1 end
        if u and not ambiguous then referenced=referenced+1 end
        bump(byClass,b.className)
        bump(byFolder,b.parent)
        local item={remoteId=b.remoteId,nameAmbiguous=ambiguous or nil,referenceMatch=u and (ambiguous and "name_ambiguous_unverified" or "name_only_unverified") or nil,path=b.path,className=b.className,parent=b.parent,clientConnections=b.connections,localOnly=b.localOnly or nil,direction=direction,
            referencedByScripts=u and u.scripts or nil,sourceMethods=u and u.methods or nil}
        if r then
            item.observed={outgoing=r.out,incoming=r.inn,returns=r.ret,samples=r.samples}
            if r.obs>0 then item.outcomes=r.outcomes end
        end
        items[#items+1]=item
    end
    local limited={}
    for i=1,math.min(#items,600) do limited[i]=items[i] end
    return {status=#base>0 and "listed" or "no_remotes",total=#base,observed=observed,notObserved=notObserved,
        withClientHandlers=withHandlers,referencedBySource=referenced,ambiguousNameRemotes=ambiguousNames,byClass=byClass,topFolders=topN(byFolder,15),
        itemsShown=#limited,itemsOmitted=#items-#limited,items=limited,
        note="V8: lien ket source->Remote chi theo TEN (name_only_unverified); ten trung bi danh dau name_ambiguous_unverified va khong tinh vao referencedBySource. Liet ke moi RemoteEvent/RemoteFunction/UnreliableRemoteEvent/Bindable thay duoc o client. 'direction' chi dung cho Remote da duoc game goi trong luc script chay; not_observed khong co nghia la khong dung. clientConnections la so handler client (OnClientEvent) neu executor co getconnections."}
end

-- ======================= COMMUNICATION =======================
local function slotRole(sl)
    local ntypes=0
    for t in pairs(sl.types) do if t~="nil" then ntypes=ntypes+1 end end
    if ntypes>1 then return "type_unstable" end
    if sl.samples<3 then return "insufficient_samples" end
    if sl.distinctN==1 and not sl.overflow then return "constant_observed" end
    return "varying_observed"
end
local function slotOut(sl,extra)
    local types={}
    for t,c in pairs(sl.types) do types[#types+1]={type=t,count=c} end
    table.sort(types,function(a,b) if a.count~=b.count then return a.count>b.count end return a.type<b.type end)
    local vals
    if sl.distinctN>0 and not sl.overflow then
        vals={}
        for k in pairs(sl.distinct) do vals[#vals+1]=k end
        table.sort(vals)
    end
    local o={types=types,samples=sl.samples,min=sl.min,max=sl.max,distinctValues=vals,distinctOverflow=sl.overflow or nil,
        longStrings=sl.longStrings,instanceClass=sl.instanceClass,role=slotRole(sl),evidence="observed_only"}
    for k,v in pairs(extra or {}) do o[k]=v end
    return o
end
function M.schemaOut(r)
    local keys={}
    for i in pairs(r.argSchema) do keys[#keys+1]=i end
    table.sort(keys)
    local out={}
    for _,i in ipairs(keys) do
        local sl=r.argSchema[i]
        local o=slotOut(sl,{position=i})
        if sl.fields then
            local fnames={}
            for fk in pairs(sl.fields) do fnames[#fnames+1]=fk end
            table.sort(fnames)
            local fl={}
            for _,fk in ipairs(fnames) do
                local f=slotOut(sl.fields[fk],{field=fk})
                f.presentInTableCalls=sl.fields[fk].samples
                f.tableCalls=sl.tableCalls
                f.optional=(sl.fields[fk].samples<(sl.tableCalls or 0)) or nil
                fl[#fl+1]=f
            end
            o.tableFields=fl
            o.tableFieldsOverflow=sl.fieldsOverflow or nil
        end
        out[#out+1]=o
    end
    return {status="Observed",definitionAvailable=false,argCounts=r.argCountSeen,positions=out,
        note="Suy ra tu cac lan game goi trong phien nay (evidence=observed_only); KHONG phai dinh nghia API. role: constant_observed/varying_observed/type_unstable/insufficient_samples (<3 mau). Gia tri chuoi ngan co the la ID vat pham hoac du lieu nguoi choi: kiem tra truoc khi chia se."}
end
function M.buildSeries()
    local keys={}
    for k in pairs(comm.series) do keys[#keys+1]=k end
    table.sort(keys)
    local out={}
    for _,k in ipairs(keys) do
        local s=comm.series[k]
        local pts={}
        for i,x in ipairs(s) do pts[i]={t=x.t,v=x.v} end
        out[#out+1]={key=k,noisy=isNoisy(k) or nil,changes=math.max(0,#pts-1),points=pts}
    end
    return {status=#out>0 and "recorded" or "no_changes_seen",sampleIntervalSeconds=1,keys=#out,droppedKeys=comm.seriesDropped,series=out,
        note="Chi ghi khi gia tri so doi (lay mau 1 giay, toi da 60 diem/khoa). Tuong quan thoi gian khong phai nhan qua; noisy=doi lien tuc (vd timer)."}
end
-- V8.4: kiem chung quy tac gameplay theo spec do nguoi dung cung cap (RUM_RULES_V1).
-- Doi chieu voi rawCalls da quan sat (stateDiff trong cua so ~2s). Day la tuong quan quan sat, khong phai chung minh server logic.
local RULES_MAX=200
function M.loadRules()
    local fname="RUM_Rules_"..tostring(game.PlaceId)..".json"
    local raw,rerr=RUM.Storage.read(fname,512*1024)
    if not raw then
        local map={fs_unavailable="reader_unavailable",not_found="no_rules_file",read_error="read_error",file_too_large="file_too_large"}
        return nil,map[rerr] or "read_error",fname
    end
    local okD,doc=pcall(function() return game:GetService("HttpService"):JSONDecode(raw) end)
    if not okD or type(doc)~="table" then return nil,"invalid_json",fname end
    if doc.schema~="RUM_RULES_V1" or type(doc.rules)~="table" then return nil,"invalid_schema",fname end
    return doc,"ok",fname
end
local function ruleCheckCall(raw,exp,tol)
    if exp.outcome and raw.outcome~=exp.outcome then return "outcome "..tostring(raw.outcome).." ~= "..tostring(exp.outcome) end
    local diff=raw.stateDiff or {}
    if type(exp.changes)=="table" then
        for _,c in ipairs(exp.changes) do
            if type(c)~="table" or type(c.key)~="string" then return "invalid_change_spec" end
            local d=diff[c.key]
            if not d then return "no_change_observed: "..c.key end
            local b,a=d.before,d.after
            if c.after~=nil and a~=c.after then return ("after %s ~= %s: %s"):format(tostring(a),tostring(c.after),c.key) end
            if type(b)=="number" and type(a)=="number" then
                local delta=a-b
                if c.delta~=nil and math.abs(delta-c.delta)>tol then return ("delta %s ~= %s: %s"):format(tostring(delta),tostring(c.delta),c.key) end
                if c.min~=nil and delta<c.min then return ("delta %s < min %s: %s"):format(tostring(delta),tostring(c.min),c.key) end
                if c.max~=nil and delta>c.max then return ("delta %s > max %s: %s"):format(tostring(delta),tostring(c.max),c.key) end
            elseif c.delta~=nil or c.min~=nil or c.max~=nil then
                return "non_numeric_state: "..c.key
            end
        end
    end
    if type(exp.noChange)=="table" then
        for _,k in ipairs(exp.noChange) do if diff[k] then return "unexpected_change: "..tostring(k) end end
    end
    if type(exp.noticeContains)=="string" then
        local want=exp.noticeContains:lower()
        local found=false
        for _,nt in ipairs(raw.notices or {}) do
            if tostring(nt.text):lower():find(want,1,true) then found=true;break end
        end
        if not found then return "notice_missing: "..exp.noticeContains end
    end
    if type(exp.serverEvent)=="string" then
        local suf="."..exp.serverEvent
        local found=false
        for _,rsp in ipairs(raw.responses or {}) do
            if rsp.remote==exp.serverEvent or tostring(rsp.remote):sub(-#suf)==suf then found=true;break end
        end
        if not found then return "server_event_missing: "..exp.serverEvent end
    end
    return nil
end
local function ruleEval(rule)
    local res={id=tostring(rule.id):sub(1,80),remote=tostring(rule.remote):sub(1,120),matched=0,verified=0,passed=0,failed=0,unverifiable=0,failures={},warnings={}}
    if type(rule.id)~="string" or type(rule.remote)~="string" or type(rule.expect)~="table" then res.verdict="invalid_rule";return res end
    local tol=tonumber(rule.tolerance) or 0
    local suffix="."..rule.remote
    for _,raw in ipairs(comm.rawCalls) do
        local match=(raw.remoteId==rule.remote) or (raw.remote==rule.remote) or (raw.remote:sub(-#suffix)==suffix)
        if match and rule.method and raw.method~=rule.method then match=false end
        if match and type(rule.argMatch)=="table" then
            for k,want in pairs(rule.argMatch) do
                local v=raw.args and raw.args.values and raw.args.values[tostring(k)]
                if v~=want then match=false;break end
            end
        end
        if match then
            res.matched=res.matched+1
            if not raw.observed then
                res.unverifiable=res.unverifiable+1
            else
                res.verified=res.verified+1
                local why=ruleCheckCall(raw,rule.expect,tol)
                if why then
                    res.failed=res.failed+1
                    if #res.failures<10 then res.failures[#res.failures+1]={callIndex=raw.callIndex,t=raw.t,args=raw.argsText,reason=why,outcome=raw.outcome,concurrentCalls=raw.concurrentCalls,trigger=raw.trigger} end
                else
                    res.passed=res.passed+1
                end
            end
        end
    end
    if type(rule.expect.changes)=="table" then
        for _,c in ipairs(rule.expect.changes) do
            if type(c)=="table" and type(c.key)=="string" and isNoisy(c.key) then res.warnings[#res.warnings+1]="noisy_key_excluded_from_diff: "..c.key end
        end
    end
    local minS=tonumber(rule.minSamples) or 1
    if res.matched==0 then res.verdict="no_data"
    elseif res.verified==0 then res.verdict="unverifiable"
    elseif res.failed>0 then res.verdict="fail"
    elseif res.passed>=minS then res.verdict="pass"
    else res.verdict="insufficient_samples" end
    if #res.warnings==0 then res.warnings=nil end
    return res
end
function M.validateRules()
    local doc,st,fname=M.loadRules()
    local out={schema="RUM_RULES_V1",status=st,filename=fname,evidence="observed_only"}
    if not doc then
        out.note="Khong co/khong doc duoc file quy tac. Tao file "..fname.." (schema RUM_RULES_V1) trong thu muc workspace cua executor. Xem RUM_Rules_example.json."
        return out
    end
    local results,summary={}, {pass=0,fail=0,no_data=0,unverifiable=0,insufficient_samples=0,invalid_rule=0}
    for ri,rule in ipairs(doc.rules) do
        if ri>RULES_MAX then out.rulesTruncated=true;break end
        local okR,res=pcall(ruleEval,type(rule)=="table" and rule or {})
        if not okR then res={id=tostring(type(rule)=="table" and rule.id or "?"),verdict="evaluation_error",error=tostring(res):sub(1,120)} end
        results[#results+1]=res
        summary[res.verdict]=(summary[res.verdict] or 0)+1
    end
    out.rules=results
    out.summary=summary
    out.rawCallsConsidered=#comm.rawCalls
    out.rawCallsUnobserved=comm.unobserved
    out.note="no_data = ban chua thuc hien hanh dong do khi quet (khong phai loi). unverifiable = co goi nhung khong do duoc ket qua (gioi han tan suat). fail/pass dua tren stateDiff trong cua so ~2s: thay doi dong thoi tu nguon khac (thu nhap tu dong...) co the gay sai lech; dung tolerance/min/max. Day la doi chieu voi du lieu quan sat, khong chung minh logic server."
    return out
end
function M.callersOut(map)
    if not map then return nil end
    local list={}
    for _,c in pairs(map) do list[#list+1]={script=c.script,source=c.source,func=c.func,line=c.line,count=c.count} end
    table.sort(list,function(a,b) if a.count~=b.count then return a.count>b.count end return tostring(a.source)<tostring(b.source) end)
    return list
end
function M.buildCommunication(timeline)
    local list={}
    local outRemotes,inRemotes,callsOut,callsIn=0,0,0,0
    for _,r in pairs(comm.remotes) do local path=r.path
        if r.out>0 then outRemotes=outRemotes+1 end
        if r.inn>0 then inRemotes=inRemotes+1 end
        callsOut=callsOut+r.out
        callsIn=callsIn+r.inn
        local sigs={}
        for s,c in pairs(r.sigs) do sigs[#sigs+1]={signature=s,count=c} end
        table.sort(sigs,function(a,b) return a.count>b.count end)
        while #sigs>4 do sigs[#sigs]=nil end
        local gaps={}
        for i=2,#r.times do
            local g=r.times[i]-r.times[i-1]
            if g>0.15 then gaps[#gaps+1]=g end
        end
        table.sort(gaps)
        list[#list+1]={remoteId=r.remoteId,callers=M.callersOut(r.callers),callersOverflow=r.callersOverflow,paramSchema=M.schemaOut(r),path=path,className=r.className,outgoing=r.out,incoming=r.inn,returns=r.ret,signatures=sigs,samples=r.samples,
            firstSeen=r.firstC and roundTo(r.firstC-comm.startedAt,2) or nil,lastSeen=r.lastC and roundTo(r.lastC-comm.startedAt,2) or nil,
            minGapSeconds=gaps[1] and roundTo(gaps[1],2) or nil,medianGapSeconds=gaps[1] and roundTo(gaps[math.ceil(#gaps/2)],2) or nil}
    end
    table.sort(list,function(a,b)
        local ta,tb=a.outgoing+a.incoming,b.outgoing+b.incoming
        if ta~=tb then return ta>tb end
        return a.path<b.path
    end)
    while #list>150 do list[#list]=nil end
    local recent={}
    local from=math.max(1,#comm.events-299)
    for i=from,#comm.events do
        local e=comm.events[i]
        recent[#recent+1]={t=roundTo(e.c-comm.startedAt,2),dir=e.dir,method=e.method,path=e.path,args=e.args,ret=e.ret,outcome=e.outcome}
    end
    -- lien ket voi dong thoi gian su kien cua RUM (state xuat hien sau khi game goi Remote)
    local linked
    if type(timeline)=="table" and type(timeline.events)=="table" and timeline.startedAtClock then
        local t0c=timeline.startedAtClock
        local win=timeline.elapsedSeconds or 0
        local byRemote={}
        for _,o in ipairs(comm.events) do
            if o.dir=="out" and o.c>=t0c and o.c<=t0c+win then
                local rel=o.c-t0c
                local rec=byRemote[o.path]
                if not rec then rec={path=o.path,calls=0,fol={}};byRemote[o.path]=rec end
                rec.calls=rec.calls+1
                local seen={}
                for _,ev in ipairs(timeline.events) do
                    local dt=(ev.t or 0)-rel
                    if dt>CORRELATE_SECONDS then break end
                    if dt>=0 and STATE_KINDS[ev.kind] then
                        local k=ev.kind.."|"..tostring(ev.path).."|"..tostring(ev.field)
                        if not seen[k] then
                            seen[k]=true
                            local f=rec.fol[k]
                            if not f then f={kind=ev.kind,path=ev.path,field=ev.field,followedInCalls=0};rec.fol[k]=f end
                            f.followedInCalls=f.followedInCalls+1
                        end
                    end
                end
            end
        end
        linked={}
        for _,rec in pairs(byRemote) do
            local fl={}
            for _,f in pairs(rec.fol) do fl[#fl+1]=f end
            table.sort(fl,function(a,b)
                if a.followedInCalls~=b.followedInCalls then return a.followedInCalls>b.followedInCalls end
                return tostring(a.path)<tostring(b.path)
            end)
            while #fl>6 do fl[#fl]=nil end
            linked[#linked+1]={path=rec.path,calls=rec.calls,followers=fl}
        end
        table.sort(linked,function(a,b) return a.calls>b.calls end)
        while #linked>40 do linked[#linked]=nil end
    end
    local rawCopy={}
    for i,x in ipairs(comm.rawCalls) do rawCopy[i]=x end
    local inCopy={}
    for i,x in ipairs(comm.rawIncoming) do inCopy[i]=x end
    local usable=comm.hook:find("^hookmetamethod")~=nil
    local okRV,ruleVal=pcall(M.validateRules)
    if not okRV then ruleVal={status="error",message=tostring(ruleVal):sub(1,160)} end
    return {ruleValidation=ruleVal,status=(callsOut+callsIn)>0 and "recorded" or (usable and "hook_ready_no_calls_seen" or "limited_no_client_to_server_hook"),
        scanId=comm.scanId,sessionId=M.sessionId,hook=comm.hook,secondsRecording=roundTo(os.clock()-comm.startedAt,1),callsRecorded=callsOut+callsIn,outgoingCalls=callsOut,incomingEvents=callsIn,
        remotesOutgoing=outRemotes,remotesIncoming=inRemotes,droppedEvents=comm.dropped,
        remotes=list,recentEvents=recent,linkedCalls=linked or {},rawCalls=rawCopy,rawIncoming=inCopy,rawIncomingDropped=comm.rawInDropped,rawIncomingNote="Su kien server->client co cau truc; respondsTo chi la gan ke thoi gian (<=2s), khong chung minh nhan qua.",rawCallsDropped=comm.rawDropped,rawCallsUnobserved=comm.unobserved,rawCallsCap=COMM_MAX_RAW,rawSchemaVersion=2,rawCallsNote="V8.3 lop du lieu tho: moi dong la 1 lan client->server duoc hook (day du cho den gioi han rawCallsCap; vuot ban thi tang rawCallsDropped). args/ret la gia tri co cau truc (_t=kieu; chuoi >200 ky tu va bang sau/lon bi cat, danh dau truncated). outcome/preState/stateDiff chi co khi observed=true; observed=false + skipReason nghia la khong do duoc ket qua (gioi han tan suat), KHONG phai khong co ket qua. preState chi gom gia tri so.",
        note="Ghi tu luc script chay (lien tuc, khong chi trong cua so quet). Tham so/phan hoi co the chua du lieu rieng tu (ten nguoi choi...). Chi ghi nhung lan GAME tu goi; script khong goi hay gui lai Remote. followers la state xuat hien sau cuoc goi trong "..tostring(CORRELATE_SECONDS).."s (thoi gian, khong phai bang chung nhan qua)."}
end

-- ======================= LOP 7: SUY LUAN DIEU KIEN SERVER =======================
local function inferHyp(hist)
    local succ,fail={}, {}
    for _,h in ipairs(hist) do
        if h.outcome=="state_changed" then succ[#succ+1]=h.pre else fail[#fail+1]=h.pre end
    end
    if #succ<1 or #fail<1 or #succ+#fail<3 then return {},"insufficient_samples" end
    local keys={}
    for _,p in ipairs(succ) do for k in pairs(p) do keys[k]=true end end
    local hyps={}
    for k in pairs(keys) do
        if not isNoisy(k) then
            local smin,smax,fmin,fmax=math.huge,-math.huge,math.huge,-math.huge
            local sc,fc=0,0
            for _,p in ipairs(succ) do
                local v=p[k]
                if type(v)=="number" then sc=sc+1;if v<smin then smin=v end;if v>smax then smax=v end end
            end
            for _,p in ipairs(fail) do
                local v=p[k]
                if type(v)=="number" then fc=fc+1;if v<fmin then fmin=v end;if v>fmax then fmax=v end end
            end
            if sc>=1 and fc>=1 then
                if fmax<smin then
                    hyps[#hyps+1]={key=k,relation="success_when_value_above",failMax=fmax,successMin=smin,samples={success=sc,fail=fc}}
                elseif fmin>smax then
                    hyps[#hyps+1]={key=k,relation="success_when_value_below",failMin=fmin,successMax=smax,samples={success=sc,fail=fc}}
                end
            end
        end
    end
    table.sort(hyps,function(a,b) return a.key<b.key end)
    while #hyps>6 do hyps[#hyps]=nil end
    return hyps,#hyps>0 and "hypotheses" or "no_separating_state"
end
function M.buildServerLink()
    local out={}
    for _,r in pairs(comm.remotes) do local path=r.path
        if r.obs>0 then
            local hyps,hstatus=inferHyp(r.history)
            local effects={}
            for k,d in pairs(r.deltas) do
                effects[#effects+1]={key=k,changes=d.n,avgDelta=roundTo(d.sum/d.n,3),min=d.min,max=d.max}
            end
            table.sort(effects,function(a,b)
                if a.changes~=b.changes then return a.changes>b.changes end
                return a.key<b.key
            end)
            while #effects>8 do effects[#effects]=nil end
            local byArg={}
            for a,o in pairs(r.argOutcomes) do byArg[#byArg+1]={args=a,stateChanged=o.state_changed,noChange=o.no_change,failureMessage=o.failure_message} end
            table.sort(byArg,function(a,b) return (a.stateChanged+a.noChange+a.failureMessage)>(b.stateChanged+b.noChange+b.failureMessage) end)
            while #byArg>6 do byArg[#byArg]=nil end
            out[#out+1]={remoteId=r.remoteId,remote=path,observedCalls=r.obs,outcomes=r.outcomes,stateEffects=effects,failureNotices=r.failureNotices,
                byArguments=byArg,hypotheses=hyps,hypothesisStatus=hstatus}
        end
    end
    table.sort(out,function(a,b)
        if a.observedCalls~=b.observedCalls then return a.observedCalls>b.observedCalls end
        return a.remote<b.remote
    end)
    while #out>60 do out[#out]=nil end
    local withHyp=0
    for _,o in ipairs(out) do if #o.hypotheses>0 then withHyp=withHyp+1 end end
    return {status=#out>0 and "inferred_from_client_observation" or "no_observed_outcomes",remotesObserved=#out,remotesWithHypotheses=withHyp,remotes=out,
        recentOutcomes=(function() local r={};local from=math.max(1,#comm.obs-59);for i=from,#comm.obs do r[#r+1]=comm.obs[i] end;return r end)(),
        note="KHONG doc duoc code server. Day la SUY LUAN tu ket qua client thay duoc sau moi lan goi (state doi / khong doi / thong bao loi). hypotheses la nguong tuong quan tu it mau (state truoc khi goi o lan thanh cong so voi that bai) - yeu, can xac nhan bang QA co phep. Thay doi do viec khac gay ra van co the bi tinh nham."}
end

-- ======================= V8.5: MO HINH CO CHE & LOGIC (tu bang chung quan sat) =======================
-- Moi "the co che" dung tu rawCalls: nhom theo tham so, hieu ung len state (delta), ty le theo tham so, cooldown suy ra tu thoi gian,
-- dieu kien that bai (nguong state truoc khi goi), lien ket source (chi theo TEN, chua xac minh). Suy luan tu client, khong phai logic server.
local function mechArgGroup(raw)
    local a=raw.args
    local vals=a and a.values
    if type(vals)~="table" then return "()" end
    local parts={}
    for i=1,math.min(a.argc or 0,4) do
        local v=vals[tostring(i)]
        local tv=type(v)
        if tv=="string" then parts[i]='"'..v:sub(1,24)..'"'
        elseif tv=="boolean" then parts[i]=tostring(v)
        elseif tv=="number" then parts[i]="#"
        elseif tv=="table" then parts[i]=(v._t=="table" or v._t=="array") and "{...}" or tostring(v._t or "?")
        else parts[i]="?" end
    end
    return "("..table.concat(parts,", ")..")"
end
local function effAdd(map,k,delta)
    local e=map[k]
    if not e then e={n=0,sum=0,min=math.huge,max=-math.huge,pos=0,neg=0};map[k]=e end
    e.n=e.n+1;e.sum=e.sum+delta
    if delta<e.min then e.min=delta end
    if delta>e.max then e.max=delta end
    if delta>0 then e.pos=e.pos+1 elseif delta<0 then e.neg=e.neg+1 end
end
local function effDir(e)
    if e.neg>0 and e.pos==0 then return "decrease" end
    if e.pos>0 and e.neg==0 then return "increase" end
    return "mixed"
end
local function effOut(map)
    local list={}
    for k,e in pairs(map) do
        list[#list+1]={key=k,changes=e.n,min=e.min,max=e.max,mean=roundTo(e.sum/e.n,3),constantDelta=(e.n>=2 and e.min==e.max) or nil,direction=effDir(e)}
    end
    table.sort(list,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
    while #list>10 do list[#list]=nil end
    return list
end
local function thresholdHyps(succ,fail,failClass)
    local keys={}
    for _,p in ipairs(succ) do for k,v in pairs(p) do if type(v)=="number" then keys[k]=true end end end
    local out={}
    for k in pairs(keys) do
        if not isNoisy(k) then
            local smin,smax,fmin,fmax,sc,fc=math.huge,-math.huge,math.huge,-math.huge,0,0
            for _,p in ipairs(succ) do local v=p[k];if type(v)=="number" then sc=sc+1;if v<smin then smin=v end;if v>smax then smax=v end end end
            for _,p in ipairs(fail) do local v=p[k];if type(v)=="number" then fc=fc+1;if v<fmin then fmin=v end;if v>fmax then fmax=v end end end
            if sc>=1 and fc>=1 then
                local rel,d1k,d1,d2k,d2
                if fmax<smin then rel="success_when_value_at_least";d1k,d1,d2k,d2="failMax",fmax,"successMin",smin
                elseif fmin>smax then rel="success_when_value_at_most";d1k,d1,d2k,d2="failMin",fmin,"successMax",smax end
                if rel then
                    out[#out+1]={key=k,relation=rel,[d1k]=d1,[d2k]=d2,samples={success=sc,fail=fc},
                        support=(sc>=2 and fc>=2) and "supported" or "weak",failClass=failClass}
                end
            end
        end
    end
    table.sort(out,function(a,b)
        if (a.support=="supported")~=(b.support=="supported") then return a.support=="supported" end
        local sa,sb=a.samples.success+a.samples.fail,b.samples.success+b.samples.fail
        if sa~=sb then return sa>sb end
        return a.key<b.key
    end)
    while #out>4 do out[#out]=nil end
    return out
end
local function mechLits(raw)
    local out={}
    local a=raw.args
    local vals=a and a.values
    if type(vals)=="table" then
        for i=1,math.min(a.argc or 0,4) do
            local v=vals[tostring(i)]
            if type(v)=="string" or type(v)=="boolean" then out[tostring(i)]=v end
        end
    end
    return out
end
local function mechSourceHints(sl,name)
    if type(sl)~="table" or type(sl.scripts)~="table" or not name then return nil end
    local hits={}
    for _,sc in ipairs(sl.scripts) do
        if type(sc.remoteCalls)=="table" then
            for _,c in ipairs(sc.remoteCalls) do
                local nm=tostring(c.expr or ""):match("([%w_ %-]+)%]?$")
                if nm==name and type(c.line)=="number" then
                    local near={}
                    for _,cd in ipairs(sc.conditions or {}) do
                        if type(cd.line)=="number" and cd.line<=c.line+2 and c.line-cd.line<=25 and #near<3 then
                            near[#near+1]={line=cd.line,text=cd.text}
                        end
                    end
                    hits[#hits+1]={script=sc.path,fn=c.fn,line=c.line,nearbyConditions=near}
                    if #hits>=4 then return {matchedBy="name_only_unverified",calls=hits} end
                end
            end
        end
    end
    if #hits==0 then return nil end
    return {matchedBy="name_only_unverified",calls=hits}
end
function M.buildMechanics(sourceLayer)
    local byRemote,order={}, {}
    for _,raw in ipairs(comm.rawCalls) do
        if raw.remoteId then
            local m=byRemote[raw.remoteId]
            if not m then m={remoteId=raw.remoteId,remote=raw.remote,method=raw.method,calls={}};byRemote[raw.remoteId]=m;order[#order+1]=m end
            m.calls[#m.calls+1]=raw
        end
    end
    local cards,econ,gapList,sugg={}, {}, {}, {}
    for _,m in ipairs(order) do
        local observed,unobs=0,0
        local groups,gOrder={}, {}
        local totals={success=0,failure_message=0,no_change=0}
        local agg,nonNum,prop={}, {}, {}
        local lastS
        local trig,resp,confounded={}, {}, 0
        local succGaps,rejSince={}, {}
        for _,raw in ipairs(m.calls) do
            local gk=mechArgGroup(raw)
            local g=groups[gk]
            if not g then
                if #gOrder>=12 then gk="(other)";g=groups[gk] end
                if not g then
                    g={args=gk,calls=0,outcomes={state_changed=0,failure_message=0,no_change=0,not_observed=0},eff={},succ={},fail={},failWeak={},lit=mechLits(raw)}
                    groups[gk]=g;gOrder[#gOrder+1]=g
                end
            end
            g.calls=g.calls+1
            if raw.trigger then
                local tk=tostring(raw.trigger.kind).."|"..tostring(raw.trigger.path).."|"..tostring(raw.trigger.label or "")
                local tt=trig[tk]
                if not tt then
                    local c=0
                    for _ in pairs(trig) do c=c+1 end
                    if c<8 then tt={kind=raw.trigger.kind,path=raw.trigger.path,label=raw.trigger.label,count=0};trig[tk]=tt end
                end
                if tt then tt.count=tt.count+1 end
            end
            for _,rsp in ipairs(raw.responses or {}) do
                local rr=resp[rsp.remote]
                if not rr then
                    local c=0
                    for _ in pairs(resp) do c=c+1 end
                    if c<8 then rr={remote=rsp.remote,count=0,lat={}};resp[rsp.remote]=rr end
                end
                if rr then
                    rr.count=rr.count+1
                    if #rr.lat<30 then rr.lat[#rr.lat+1]=rsp.latency or 0 end
                end
            end
            if raw.concurrentCalls then confounded=confounded+1 end
            if not raw.observed then
                unobs=unobs+1
                g.outcomes.not_observed=g.outcomes.not_observed+1
            else
                observed=observed+1
                local oc=raw.outcome or "no_change"
                g.outcomes[oc]=(g.outcomes[oc] or 0)+1
                if oc=="state_changed" then
                    totals.success=totals.success+1
                    if raw.preState then g.succ[#g.succ+1]=raw.preState end
                    for k,d in pairs(raw.stateDiff or {}) do
                        if type(d.before)=="number" and type(d.after)=="number" then
                            local dl=d.after-d.before
                            effAdd(g.eff,k,dl);effAdd(agg,k,dl)
                            for pos=1,3 do
                                local av=raw.args and raw.args.values and raw.args.values[tostring(pos)]
                                if type(av)=="number" and av~=0 then
                                    prop[pos]=prop[pos] or {}
                                    local l=prop[pos][k]
                                    if not l then l={};prop[pos][k]=l end
                                    if #l<60 then l[#l+1]={a=av,d=dl} end
                                end
                            end
                        else
                            nonNum[k]=(nonNum[k] or 0)+1
                        end
                    end
                    if lastS then succGaps[#succGaps+1]=raw.t-lastS end
                    lastS=raw.t
                else
                    totals[oc]=(totals[oc] or 0)+1
                    if raw.preState then
                        if oc=="failure_message" then g.fail[#g.fail+1]=raw.preState else g.failWeak[#g.failWeak+1]=raw.preState end
                    end
                    if lastS then rejSince[#rejSince+1]=raw.t-lastS end
                end
            end
        end
        -- ty le delta theo tham so so
        local proportional={}
        for pos,bykey in pairs(prop) do
            for k,l in pairs(bykey) do
                if #l>=3 then
                    local distinct,seen={}, 0
                    local rmin,rmax,rsum=math.huge,-math.huge,0
                    for _,pr in ipairs(l) do
                        if not distinct[pr.a] then distinct[pr.a]=true;seen=seen+1 end
                        local r=pr.d/pr.a
                        if r<rmin then rmin=r end
                        if r>rmax then rmax=r end
                        rsum=rsum+r
                    end
                    if seen>=2 and (rmax-rmin)<=1e-6*math.max(1,math.abs(rsum/#l)) then
                        proportional[#proportional+1]={argPosition=pos,key=k,ratio=roundTo(rsum/#l,6),samples=#l}
                    end
                end
            end
        end
        table.sort(proportional,function(a,b) if a.key~=b.key then return a.key<b.key end return a.argPosition<b.argPosition end)
        while #proportional>6 do proportional[#proportional]=nil end
        -- cooldown suy ra tu thoi gian
        local cooldown
        if #succGaps>=2 and #rejSince>=2 then
            local minS=math.huge
            for _,gp in ipairs(succGaps) do if gp<minS then minS=gp end end
            local short,maxShort=0,0
            for _,rs in ipairs(rejSince) do if rs<minS then short=short+1;if rs>maxShort then maxShort=rs end end end
            if short>=2 then
                cooldown={status="candidate",lowerBoundSeconds=roundTo(maxShort,2),upperBoundSeconds=roundTo(minS,2),rejectsBelowUpper=short,rejectsTotal=#rejSince,successGaps=#succGaps,evidence="inferred_timing_only"}
            end
        end
        if not cooldown then cooldown={status="insufficient_data"} end
        -- dieu kien that bai theo nhom tham so
        local fcs={}
        for _,g in ipairs(gOrder) do
            if #g.succ>=1 then
                local failSet,class=g.fail,"failure_message"
                if #failSet==0 then failSet,class=g.failWeak,"no_change" end
                if #failSet>=1 then
                    for _,h in ipairs(thresholdHyps(g.succ,failSet,class)) do h.args=g.args;fcs[#fcs+1]=h end
                end
            end
        end
        while #fcs>6 do fcs[#fcs]=nil end
        -- mau hinh
        local dec,inc,mixed,nn=0,0,0,0
        for _,e in pairs(agg) do
            local d=effDir(e)
            if d=="decrease" then dec=dec+1 elseif d=="increase" then inc=inc+1 else mixed=mixed+1 end
        end
        for _ in pairs(nonNum) do nn=nn+1 end
        local pattern
        if observed==0 then pattern="not_observed"
        elseif totals.success==0 then pattern="no_effect_observed"
        elseif mixed>0 then pattern="mixed_effects"
        elseif dec>0 and (inc>0 or nn>0) then pattern="exchange"
        elseif dec>0 then pattern="spend"
        elseif inc>0 then pattern="reward"
        elseif nn>0 then pattern="state_change"
        else pattern="no_effect_observed" end
        for k,e in pairs(agg) do
            local d=effDir(e)
            if d~="mixed" then
                local ec=econ[k]
                if not ec then ec={sources={},sinks={}};econ[k]=ec end
                local nm=tail(m.remote,2)
                if d=="increase" then ec.sources[nm]=true else ec.sinks[nm]=true end
            end
        end
        -- do tin cay + khoang trong
        local confLevel,reasons="low",{}
        if observed>=8 and totals.success>=3 then confLevel="high" elseif observed>=3 then confLevel="medium" end
        reasons[#reasons+1]=("observed=%d success=%d"):format(observed,totals.success)
        local gaps={}
        if totals.success>0 and totals.failure_message==0 and totals.no_change==0 then gaps[#gaps+1]="no_failure_branch_observed" end
        if totals.success==0 and observed>0 then gaps[#gaps+1]="no_success_sample" end
        if #gOrder==1 and observed>0 then gaps[#gaps+1]="single_argument_variant" end
        if unobs>observed then gaps[#gaps+1]="mostly_unobserved_calls" end
        if observed==0 then gaps[#gaps+1]="no_observed_outcomes" end
        for _,gp in ipairs(gaps) do gapList[#gapList+1]={remote=tail(m.remote,3),gap=gp} end
        local gout={}
        for _,g in ipairs(gOrder) do gout[#gout+1]={args=g.args,literalArgs=next(g.lit) and g.lit or nil,calls=g.calls,outcomes=g.outcomes,effects=effOut(g.eff)} end
        local trigOut={}
        for _,tt in pairs(trig) do trigOut[#trigOut+1]=tt end
        table.sort(trigOut,function(a,b) if a.count~=b.count then return a.count>b.count end return tostring(a.path)<tostring(b.path) end)
        local respOut={}
        for _,rr in pairs(resp) do
            table.sort(rr.lat)
            respOut[#respOut+1]={remote=rr.remote,count=rr.count,medianLatencySeconds=roundTo(rr.lat[math.ceil(#rr.lat/2)] or 0,3)}
        end
        table.sort(respOut,function(a,b) if a.count~=b.count then return a.count>b.count end return a.remote<b.remote end)
        -- rule de xuat tu quan sat (baseline, CHUA xac minh)
        local rnm=tail(m.remote,2)
        local rid=(rnm:gsub("[^%w_]","_"))
        for gi,g in ipairs(gOrder) do
            if g.outcomes.state_changed>=3 and #sugg<60 then
                local ch={}
                for k,e in pairs(g.eff) do
                    if e.n>=3 and e.min==e.max then ch[#ch+1]={key=k,delta=e.min} end
                end
                if #ch>0 then
                    table.sort(ch,function(a,b) return a.key<b.key end)
                    sugg[#sugg+1]={id=("auto_%s_%d"):format(rid,gi),remote=rnm,method=m.method,argMatch=next(g.lit) and g.lit or nil,
                        expect={outcome="state_changed",changes=ch},tolerance=0,minSamples=3,source="observed_baseline_unverified"}
                end
            end
            if g.outcomes.failure_message>=2 and #g.fail>=2 and #sugg<60 then
                local nc={}
                for k in pairs(g.eff) do nc[#nc+1]=k end
                table.sort(nc)
                sugg[#sugg+1]={id=("auto_%s_%d_fail"):format(rid,gi),remote=rnm,method=m.method,argMatch=next(g.lit) and g.lit or nil,
                    expect={outcome="failure_message",noChange=#nc>0 and nc or nil},minSamples=2,source="observed_baseline_unverified"}
            end
        end
        local name=m.remote:match("([^%.]+)$")
        cards[#cards+1]={remoteId=m.remoteId,remote=m.remote,method=m.method,calls=#m.calls,observedCalls=observed,unobservedCalls=unobs,
            outcomes=totals,pattern=pattern,gated=(totals.success>0 and (totals.failure_message>0 or totals.no_change>0)) or nil,
            effects=effOut(agg),proportionalToArgument=proportional,cooldown=cooldown,failureConditions=fcs,
            argumentGroups=gout,sourceHints=mechSourceHints(sourceLayer,name),
            triggers=#trigOut>0 and trigOut or nil,serverResponses=#respOut>0 and respOut or nil,confoundedObservations=confounded>0 and confounded or nil,
            confidence={level=confLevel,basis=reasons},gaps=gaps,evidence="client_observation_only"}
    end
    table.sort(cards,function(a,b)
        if a.observedCalls~=b.observedCalls then return a.observedCalls>b.observedCalls end
        return a.remote<b.remote
    end)
    while #cards>60 do cards[#cards]=nil end
    local econList={}
    for k,ec in pairs(econ) do
        local so,si={}, {}
        for nm in pairs(ec.sources) do so[#so+1]=nm end
        for nm in pairs(ec.sinks) do si[#si+1]=nm end
        table.sort(so);table.sort(si)
        while #so>6 do so[#so]=nil end
        while #si>6 do si[#si]=nil end
        econList[#econList+1]={key=k,increasedBy=so,decreasedBy=si}
    end
    table.sort(econList,function(a,b) return a.key<b.key end)
    while #econList>30 do econList[#econList]=nil end
    -- chuoi goi lien tiep (thoi gian ke nhau, khong chung minh phu thuoc)
    local pc,prev={}, nil
    for _,raw in ipairs(comm.rawCalls) do
        if prev and prev.remoteId~=raw.remoteId and raw.t>=prev.t and raw.t-prev.t<=10 then
            local key=tostring(prev.remoteId).."->"..tostring(raw.remoteId)
            local p=pc[key]
            if not p then p={from=tail(prev.remote,3),to=tail(raw.remote,3),count=0,gaps={}};pc[key]=p end
            p.count=p.count+1
            if #p.gaps<30 then p.gaps[#p.gaps+1]=raw.t-prev.t end
        end
        prev=raw
    end
    local seq={}
    for _,p in pairs(pc) do
        if p.count>=3 then
            table.sort(p.gaps)
            seq[#seq+1]={from=p.from,to=p.to,count=p.count,medianGapSeconds=roundTo(p.gaps[math.ceil(#p.gaps/2)],2)}
        end
    end
    table.sort(seq,function(a,b) if a.count~=b.count then return a.count>b.count end if a.from~=b.from then return a.from<b.from end return a.to<b.to end)
    while #seq>20 do seq[#seq]=nil end
    while #gapList>60 do gapList[#gapList]=nil end
    return {schema="RUM_MECHANICS_V1",status=#cards>0 and "built_from_observed_calls" or "no_calls_recorded",
        remotesWithCalls=#order,mechanics=cards,economy=econList,sequences=seq,coverageGaps=gapList,
        suggestedRules={schema="RUM_RULES_V1",rules=sugg,
            note="De xuat tu CHINH quan sat nay (baseline), CHUA xac minh: hay doi chieu voi quy tac game that roi moi dung. Rule chi dung gia tri delta khong doi (>=3 mau) va nhanh that bai co thong bao (>=2 mau). Tham so chuoi co the la du lieu nguoi choi: kiem tra truoc khi chia se."},
        note="Moi the co che duoc dung tu cac lan goi quan sat trong phien nay. pattern/cooldown/failureConditions la SUY LUAN tu client (state truoc/sau trong cua so ~2s), khong phai code server; support=weak nghia la it hon 2 mau moi nhom. sourceHints chi khop theo TEN Remote (name_only_unverified). sequences la cac cap goi ke nhau trong 10s, khong chung minh phu thuoc. coverageGaps chi ra dieu can choi them de bang chung day du hon."}
end

-- ======================= COVERAGE 7 LOP + REMOTE INVENTORY =======================
function M.buildLayers(snap)
    local a=snap.analysis or {}
    local gp=a.gameplay or {}
    local rt=a.runtime or {}
    local src=snap.sourceLayer or {}
    local cm=snap.communication or {}
    local inv=snap.remoteInventory or {}
    local sl=snap.serverLink or {}
    local tl=snap.eventTimeline or {}
    local obs=snap.observation or {}
    local layers={}
    local function add(id,name,goal,pct,status,evidence,missing)
        layers[#layers+1]={id=id,name=name,goal=goal,coveragePct=roundTo(math.clamp(pct,0,100),1),status=status,evidence=evidence,missing=missing}
    end
    -- 1
    do
        local total,an=src.clientScripts or 0,src.analyzed or 0
        local st=src.stats or {}
        local ev={("%d/%d script client da giai ma"):format(an,total),
            ("%d dieu kien, %d cong thuc, %d hang so trich xuat"):format(st.conditions or 0,st.formulas or 0,st.constants or 0),
            ("%d tham chieu Remote trong source, %d require"):format(st.remoteRefs or 0,st.requires or 0)}
        local miss={}
        if (src.serverScriptsSkipped or 0)>0 then miss[#miss+1]=("%d Script server khong doc duoc tu client"):format(src.serverScriptsSkipped) end
        if src.status=="decompile_unavailable" then miss[#miss+1]="Executor khong co decompile" end
        if src.status=="partial_time_budget" or src.status=="partial_script_cap" then miss[#miss+1]="Bi gioi han thoi gian/so script: "..tostring(src.status) end
        if (src.timeouts or 0)>0 then miss[#miss+1]=("%d script timeout khi giai ma"):format(src.timeouts) end
        miss[#miss+1]="Cong thuc phia server khong the thay"
        add("1_source_logic","Source & Logic","Hieu co che, dieu kien, cong thuc gameplay",total>0 and an/total*100 or 0,tostring(src.status or "not_run"),ev,miss)
    end
    -- 2
    do
        local total,seen=inv.total or 0,inv.observed or 0
        local ev={("%d/%d Remote da co luu luong quan sat"):format(seen,total),
            ("%d goi ra, %d su kien vao; hook: %s"):format(cm.outgoingCalls or 0,cm.incomingEvents or 0,tostring(cm.hook or "?"):sub(1,40))}
        local miss={}
        if total-seen>0 then miss[#miss+1]=("%d Remote chua thay duoc goi - hay thao tac trong game"):format(total-seen) end
        if tostring(cm.hook or ""):find("unavailable") then miss[#miss+1]="Khong ghi duoc client->server (thieu hookmetamethod)" end
        add("2_communication","Communication","Hieu giao tiep va ket qua xu ly",total>0 and seen/total*100 or 0,tostring(cm.status or "not_run"),ev,miss)
    end
    -- 3
    do
        local vcount=(gp.state and gp.state.valueCount) or 0
        local grp=(rt.groups or {}).Value or {}
        local obsV=grp.observedAtBaseline or 0
        local ev={("%d/%d Value doc duoc luc baseline, %d thay doi"):format(obsV,vcount,grp.changedObjects or 0),
            ("%d Value trong leaderstats"):format((gp.state and gp.state.leaderstatsValues) or 0)}
        local miss={}
        if vcount==0 then miss[#miss+1]="Khong tim thay Value nao (game co the luu gia tri bang attribute/UI)" end
        miss[#miss+1]="Gia tri chi nam o server khong thay duoc"
        add("3_gameplay_values","Gameplay Values","Tien, cap do, suc manh, tai nguyen, chi so",vcount>0 and math.min(100,obsV/vcount*100) or 0,vcount>0 and "observed" or "no_values",ev,miss)
    end
    -- 4
    do
        local samples=#(obs.samples or {})
        local window=tl.windowSeconds or EVENT_WINDOW_SECONDS
        local ela=tl.elapsedSeconds or 0
        local inter=((rt.interactions or {}).interactionCount) or 0
        local pct=(samples/SAMPLE_COUNT*40)+(math.min(1,ela/math.max(1,window))*40)+(inter>0 and 20 or 0)
        local ev={("%d/%d mau trang thai, cua so su kien %.0f/%ds, %d su kien"):format(samples,SAMPLE_COUNT,ela,window,tl.count or 0),
            ("%d thao tac cua ban duoc ghi, %d thay doi giua cac mau"):format(inter,obs.changedAcrossSamples or 0)}
        local miss={}
        if inter==0 then miss[#miss+1]="Chua ghi duoc thao tac nao - hay choi trong cua so ghi" end
        miss[#miss+1]="Chi lay mau cuc bo, co the bo sot su kien ngan"
        add("4_runtime","Runtime","Hanh dong, thay doi trang thai, ket qua",pct,tostring(tl.status or "not_recorded"),ev,miss)
    end
    -- 5
    do
        local integ=snap.integrity or {}
        local enum,ret=integ.enumerated or 0,integ.retained or 0
        local bal=integ.accountingBalanced
        local pct=bal and 100 or (enum>0 and ret/enum*100 or 0)
        local ev={("%d Instance liet ke, %d luu, doi chieu %s"):format(enum,ret,bal and "khop" or "LECH"),
            ("%d co properties, %d co attributes, %d co tags"):format(integ.withProperties or 0,integ.withAttributes or 0,integ.withTags or 0)}
        local miss={}
        if snap.streamingEnabled then miss[#miss+1]="StreamingEnabled: chi thay vung da tai" end
        miss[#miss+1]="Doi tuong chi co o server khong thay duoc"
        add("5_explorer","Explorer","Xac dinh cau truc va doi tuong gameplay",pct,bal and "balanced" or "unbalanced",ev,miss)
    end
    -- 6
    do
        local btn=((snap.byClass or {}).TextButton or 0)+((snap.byClass or {}).ImageButton or 0)
        local watched=(tl.watched or {}).buttons or 0
        local ui=rt.uiFlow or {}
        local ev={("%d ScreenGui, %d nut, %d nut duoc theo doi bam"):format((gp.gui and gp.gui.screenGuiCount) or 0,btn,watched),
            ("%d panel bat/tat quan sat, %d thao tac UI"):format(ui.panelCount or 0,ui.interactionCount or 0)}
        local miss={}
        if (ui.panelCount or 0)==0 then miss[#miss+1]="Chua thay panel nao bat/tat - hay mo/dong menu khi quet" end
        if btn>800 then miss[#miss+1]="So nut vuot gioi han theo doi (800)" end
        add("6_ui","UI","Xac dinh menu, chuc nang va thao tac",btn>0 and math.min(100,watched/btn*100) or 0,tostring(ui.status or "not_recorded"),ev,miss)
    end
    -- 7
    do
        local eligible=cm.remotesOutgoing or 0
        local got=sl.remotesObserved or 0
        local ev={("%d/%d Remote co ket qua truoc/sau"):format(got,eligible),("%d Remote co gia thuyet dieu kien"):format(sl.remotesWithHypotheses or 0)}
        local miss={"Chi la suy luan tu phia client; code server khong doc duoc","Can nhieu mau thanh cong + that bai de co gia thuyet"}
        add("7_server_link","Lien ket he thong gameplay (dieu kien Server)","Dieu kien xu ly phia Server (suy luan)",eligible>0 and got/eligible*100 or 0,tostring(sl.status or "not_run"),ev,miss)
    end
    -- remote inventory
    do
        local total=inv.total or 0
        local ev={("%d Remote/Bindable liet ke (%d co handler client, %d duoc source tham chieu)"):format(total,inv.withClientHandlers or 0,inv.referencedBySource or 0),
            ("%d da thay luu luong, %d chua"):format(inv.observed or 0,inv.notObserved or 0)}
        add("8_remote_inventory","Remote Inventory","Biet game co nhung giao tiep nao",total>0 and 100 or 0,tostring(inv.status or "not_run"),ev,{"Remote chi ton tai o server khong liet ke duoc"})
    end
    local sum=0
    for _,l in ipairs(layers) do sum=sum+l.coveragePct end
    return {schema="RUM_LAYERS_V1",overallPct=roundTo(sum/#layers,1),layers=layers,
        note="coveragePct la ty le bang chung thu duoc cho tung lop, KHONG phai ty le hieu game. Lop 7 chi la suy luan."}
end
-- ======================= V8.7: STATIC MODEL (do thi require, bang cau hinh, cho goi Remote, doi chieu voi quan sat) =======================
function M.buildStaticModel(snap)
    local src=snap.sourceLayer or {}
    local scripts=src.scripts or {}
    local mech=snap.mechanics or {}
    local modByName={}
    for _,sc in ipairs(scripts) do
        if sc.className=="ModuleScript" and type(sc.path)=="string" then
            local nm=sc.path:match("([^%.]+)$")
            if nm then
                local l=modByName[nm]
                if not l then l={};modByName[nm]=l end
                l[#l+1]=sc.path
            end
        end
    end
    local edges,resolved,ambiguous,unresolved,reqCount={}, 0,0,0,{}
    for _,sc in ipairs(scripts) do
        for _,expr in ipairs(sc.requires or {}) do
            local e=tostring(expr)
            local nm=e:match('["\']([%w_ %-]+)["\']%s*%]?%s*$') or e:match("([%w_]+)%s*$")
            local cand=nm and modByName[nm]
            local to,res
            if cand and #cand==1 then
                to=cand[1];res="resolved_by_name_unverified";resolved=resolved+1
                reqCount[to]=(reqCount[to] or 0)+1
            elseif cand and #cand>1 then
                res="ambiguous_name";ambiguous=ambiguous+1
            else
                res="unresolved";unresolved=unresolved+1
            end
            if #edges<400 then edges[#edges+1]={from=sc.path,expr=e:sub(1,80),to=to,resolution=res} end
        end
    end
    local hubs={}
    for to,c in pairs(reqCount) do if c>=3 then hubs[#hubs+1]={module=to,requiredBy=c} end end
    table.sort(hubs,function(a,b) if a.requiredBy~=b.requiredBy then return a.requiredBy>b.requiredBy end return a.module<b.module end)
    while #hubs>10 do hubs[#hubs]=nil end
    local cfg={modules=0,tables=0,leaves=0,gameplayLeaves=0}
    local index,gameIndex={}, {}
    for _,sc in ipairs(scripts) do
        if sc.configTables then
            cfg.modules=cfg.modules+1
            for _,t in ipairs(sc.configTables) do
                cfg.tables=cfg.tables+1
                for _,lf in ipairs(t.leaves or {}) do
                    cfg.leaves=cfg.leaves+1
                    local rec={module=sc.path,table=t.name,path=lf.path,value=lf.value,gameplay=lf.gameplay}
                    if lf.gameplay then
                        cfg.gameplayLeaves=cfg.gameplayLeaves+1
                        if #gameIndex<60 then gameIndex[#gameIndex+1]=rec end
                    end
                    if #index<600 then index[#index+1]=rec end
                end
            end
        end
    end
    local sites={}
    for _,sc in ipairs(scripts) do
        for _,rm in ipairs(sc.remotes or {}) do
            if rm.argsPreview and (rm.method=="FireServer" or rm.method=="InvokeServer") and #sites<60 then
                sites[#sites+1]={script=sc.path,remote=rm.name,method=rm.method,line=rm.line,argsPreview=rm.argsPreview,literalOnly=rm.argsLiteral}
            end
        end
    end
    cfg.callSitesWithArgs=#sites
    -- doi chieu: delta khong doi quan sat duoc == gia tri cau hinh trong source
    local cross={}
    for _,card in ipairs(mech.mechanics or {}) do
        local lits={}
        for _,g in ipairs(card.argumentGroups or {}) do
            for _,v in pairs(g.literalArgs or {}) do if type(v)=="string" then lits[#lits+1]=v:lower() end end
        end
        for _,ef in ipairs(card.effects or {}) do
            if ef.constantDelta and ef.changes>=2 and #cross<30 then
                local want=math.abs(ef.mean)
                local byName,byValue={}, {}
                for _,lf in ipairs(index) do
                    if type(lf.value)=="number" and math.abs(lf.value-want)<1e-9 then
                        local pl=lf.path:lower()
                        local named=false
                        for _,l in ipairs(lits) do if pl:find(l,1,true) then named=true;break end end
                        local m={module=lf.module,path=lf.table.."."..lf.path,value=lf.value}
                        if named then if #byName<3 then byName[#byName+1]=m end
                        elseif #byValue<3 then byValue[#byValue+1]=m end
                    end
                end
                if #byName>0 then
                    cross[#cross+1]={remote=card.remote,key=ef.key,observedDelta=ef.mean,match="name_in_path",configMatches=byName}
                elseif #byValue>0 then
                    cross[#cross+1]={remote=card.remote,key=ef.key,observedDelta=ef.mean,match="value_only",coincidencePossible=true,configMatches=byValue}
                end
            end
        end
    end
    return {schema="RUM_STATIC_MODEL_V1",status=#scripts>0 and "built" or "no_source_layer",
        moduleGraph={edges=edges,resolvedByName=resolved,ambiguous=ambiguous,unresolved=unresolved,hubs=hubs},
        configSummary=cfg,configIndex=gameIndex,callSites=sites,crossChecks=cross,
        note="Do thi require va doi chieu chi khop theo TEN (name_only_unverified). configTables doc bang literal (so, chuoi, boolean) trong ModuleScript; gia tri la bieu thuc (Vector3.new, ham...) bi bo qua. crossChecks: match=name_in_path nghia la ten tham so xuat hien trong duong dan config; value_only co the chi la trung hop so. Config client co the khac gia tri server dung."}
end

-- ======================= V8.6: BA CHE DO QUET (Static / Dynamic / Game Rules) =======================
-- Tong hop tu cac lop da co. coveragePct = ty le bang chung thu duoc, KHONG phai ty le hieu game.
function M.buildModes(snap)
    local byId={}
    for _,l in ipairs((snap.layers and snap.layers.layers) or {}) do byId[l.id]=l end
    local function pct(id) local l=byId[id];return l and l.coveragePct or 0 end
    local function first(id,list) local l=byId[id];return l and l[list] and l[list][1] or nil end
    local src=snap.sourceLayer or {}
    local cm=snap.communication or {}
    local mech=snap.mechanics or {}
    local rv=cm.ruleValidation or {}
    local modes={}
    local function mk(id,name,goal,p,status,ev,miss)
        return {id=id,name=name,goal=goal,coveragePct=roundTo(math.clamp(p,0,100),1),status=status,evidence=ev,missing=miss,isMode=true}
    end
    -- STATIC: cau truc + ma nguon hop le
    do
        local okS,bad,capped=0,0,0
        for _,sc in ipairs(src.scripts or {}) do
            if sc.status=="ok" then
                if sc.lexError or (sc.unbalancedBlocks or 0)~=0 then bad=bad+1 else okS=okS+1 end
                if sc.capsHit or sc.linesTruncated or sc.lexTruncated then capped=capped+1 end
            end
        end
        local readable=okS+bad
        local validPct=readable>0 and okS/readable*100 or 0
        local sm=snap.staticModel or {}
        local cs=sm.configSummary or {}
        local mg=sm.moduleGraph or {}
        local edgesTotal=(mg.resolvedByName or 0)+(mg.ambiguous or 0)+(mg.unresolved or 0)
        local depthPct=(((cs.modules or 0)>0) and 100 or 0)/3+(edgesTotal>0 and (mg.resolvedByName or 0)/edgesTotal*100 or 0)/3+(((cs.callSitesWithArgs or 0)>0) and 100 or 0)/3
        local p=pct("5_explorer")*0.30+pct("1_source_logic")*0.30+pct("8_remote_inventory")*0.10+validPct*0.15+depthPct*0.15
        local ev={}
        local e1=first("5_explorer","evidence");if e1 then ev[#ev+1]=e1 end
        local e2=first("1_source_logic","evidence");if e2 then ev[#ev+1]=e2 end
        ev[#ev+1]=("%d/%d script doc duoc co khoi can bang (hop le), %d script bi cat gioi han"):format(okS,readable,capped)
        local e3=first("8_remote_inventory","evidence");if e3 then ev[#ev+1]=e3 end
        ev[#ev+1]=("%d module co bang cau hinh (%d bang, %d gia tri, %d lien quan gameplay); %d cho goi Remote co tham so"):format(cs.modules or 0,cs.tables or 0,cs.leaves or 0,cs.gameplayLeaves or 0,cs.callSitesWithArgs or 0)
        ev[#ev+1]=("%d canh require: %d giai duoc theo ten, %d trung ten, %d khong giai duoc"):format(edgesTotal,mg.resolvedByName or 0,mg.ambiguous or 0,mg.unresolved or 0)
        local miss={}
        if src.configCapped then miss[#miss+1]="Bang cau hinh vuot gioi han 1500 gia tri: mot so module bi bo qua" end
        if bad>0 then miss[#miss+1]=("%d script co loi tokenizer/khoi khong can bang: phan tich co the thieu"):format(bad) end
        if capped>0 then miss[#miss+1]=("%d script cham gioi han (xem capsHit trong sourceLogic)"):format(capped) end
        if (src.serverScriptsSkipped or 0)>0 then miss[#miss+1]=("%d Script server khong doc duoc tu client"):format(src.serverScriptsSkipped) end
        if src.status=="decompile_unavailable" then miss[#miss+1]="Executor khong co decompile: khong doc duoc source" end
        modes[#modes+1]=mk("static","Static Scan","Cấu trúc và mã nguồn hợp lệ",p,tostring(src.status or "not_run"),ev,miss)
    end
    -- DYNAMIC: hanh vi thuc te
    do
        local rawN,obsN=#comm.rawCalls,0
        for _,r in ipairs(comm.rawCalls) do if r.observed then obsN=obsN+1 end end
        local obsPct=rawN>0 and obsN/rawN*100 or 0
        local keys=(snap.stateSeries and snap.stateSeries.keys) or 0
        local linked,trigN,confN=0,0,0
        for _,r in ipairs(comm.rawCalls) do
            if r.trigger or (r.responses and #r.responses>0) then linked=linked+1 end
            if r.trigger then trigN=trigN+1 end
            if r.concurrentCalls then confN=confN+1 end
        end
        local linkPct=rawN>0 and linked/rawN*100 or 0
        local p=pct("2_communication")*0.25+pct("4_runtime")*0.25+obsPct*0.20+math.min(1,keys/5)*100*0.15+linkPct*0.15
        local ev={
            ("%d lan goi Remote ghi tho, %d do duoc ket qua (%.0f%%), %d khong do duoc"):format(rawN,obsN,obsPct,comm.unobserved or 0),
            ("%d khoa state co chuoi thoi gian"):format(keys),
            ("%d su kien server->client co cau truc; %d lan goi gan voi nut/prompt UI, %d lan goi co phan hoi server ke ben, %d lan goi bi nhieu boi goi dong thoi"):format(#comm.rawIncoming,trigN,linked-trigN>0 and linked-trigN or 0,confN)}
        local e1=first("4_runtime","evidence");if e1 then ev[#ev+1]=e1 end
        local miss={}
        if rawN==0 then miss[#miss+1]="Chua ghi duoc lan goi Remote nao - hay thao tac trong game khi scanner dang chay" end
        if rawN>0 and (comm.unobserved or 0)>obsN then miss[#miss+1]="Phan lon lan goi khong do duoc ket qua (goi qua day): choi cham hon" end
        if tostring(cm.hook or ""):find("unavailable") then miss[#miss+1]="Khong ghi duoc client->server (thieu hookmetamethod)" end
        local m4=byId["4_runtime"] and byId["4_runtime"].missing
        if m4 and m4[1] then miss[#miss+1]=m4[1] end
        modes[#modes+1]=mk("dynamic","Dynamic Scan","Dữ liệu hành vi thực tế",p,tostring(cm.status or "not_run"),ev,miss)
    end
    -- GAME RULES: quy tac + ket qua kiem thu
    do
        local rs=rv.summary or {}
        local total=0
        for _,v in pairs(rs) do total=total+v end
        local verified=(rs.pass or 0)+(rs.fail or 0)
        local cards=mech.mechanics or {}
        local medhigh,gated,cd,noFail=0,0,0,0
        for _,c in ipairs(cards) do
            if c.confidence and c.confidence.level~="low" then medhigh=medhigh+1 end
            if c.gated then gated=gated+1 end
            if c.cooldown and c.cooldown.status=="candidate" then cd=cd+1 end
            for _,g in ipairs(c.gaps or {}) do if g=="no_failure_branch_observed" then noFail=noFail+1 end end
        end
        local mechPct=#cards>0 and medhigh/#cards*100 or 0
        local loaded=(rv.status=="ok") and total>0
        local p=loaded and ((verified/total*100)*0.6+mechPct*0.4) or (mechPct*0.4)
        local status=not loaded and "no_rules_file" or ((rs.fail or 0)>0 and "has_failures" or ((rs.pass or 0)>0 and "passing" or "no_verified_rules"))
        local ev={}
        if loaded then
            ev[#ev+1]=("%d rule: %d pass, %d fail, %d chua choi (no_data), %d khong do duoc"):format(total,rs.pass or 0,rs.fail or 0,rs.no_data or 0,rs.unverifiable or 0)
        end
        ev[#ev+1]=("%d co che suy ra tu quan sat (%d do tin cay >= medium, %d co dieu kien/gated, %d co cooldown du doan)"):format(#cards,medhigh,gated,cd)
        ev[#ev+1]=("%d state co nguon tang/giam, %d chuoi goi lien tiep"):format(#(mech.economy or {}),#(mech.sequences or {}))
        local miss={}
        if not loaded then miss[#miss+1]="Chua co file RUM_Rules_<PlaceId>.json: khong co ket qua kiem chung mong doi (xem RUM_Rules_example.json); diem toi da 40%" end
        if (rs.no_data or 0)>0 then miss[#miss+1]=("%d rule chua duoc choi (no_data)"):format(rs.no_data) end
        if noFail>0 then miss[#miss+1]=("%d co che chua thu nhanh that bai"):format(noFail) end
        local sr=mech.suggestedRules
        if sr and #(sr.rules or {})>0 then
            ev[#ev+1]=("%d rule de xuat tu quan sat (baseline chua xac minh)%s"):format(#sr.rules,sr.file and (" -> file "..tostring(sr.file)) or "")
            if not loaded then miss[#miss+1]="Co rule de xuat: kiem tra roi doi ten thanh RUM_Rules_<PlaceId>.json de kiem chung that" end
        end
        local sm2=snap.staticModel or {}
        if #(sm2.crossChecks or {})>0 then ev[#ev+1]=("%d hieu ung khong doi khop gia tri cau hinh trong source (xem staticModel.crossChecks)"):format(#sm2.crossChecks) end
        miss[#miss+1]="Logic server khong doc duoc: day la doi chieu voi du lieu quan sat"
        modes[#modes+1]=mk("gameRules","Game Rules","Quy tắc gameplay và kết quả kiểm thử",p,status,ev,miss)
    end
    return {schema="RUM_SCAN_MODES_V1",modes={static=modes[1],dynamic=modes[2],gameRules=modes[3]},
        note="Ba che do tong hop tu cac lop da co. coveragePct la ty le bang chung thu duoc (static: explorer/source/remote/hop le khoi; dynamic: goi Remote/runtime/ty le do duoc/chuoi state; rules: ket qua rule + do tin cay co che), KHONG phai ty le hieu game."}
end

function M.writeSuggestedRules(snap)
    local sr=snap.mechanics and snap.mechanics.suggestedRules
    if type(sr)~="table" or #(sr.rules or {})==0 then return end
    if type(writefile)~="function" then sr.file="writefile_unavailable";return end
    local fname="RUM_Rules_suggested_"..tostring(game.PlaceId)..".json"
    local ok,data=pcall(function() return game:GetService("HttpService"):JSONEncode({schema="RUM_RULES_V1",rules=sr.rules}) end)
    if not ok then sr.file="encode_error";return end
    local okW=RUM.Storage.write(fname,data)
    sr.file=okW and fname or "write_error"
end
function M.refresh(snap)
    if snap.commFrozen then return end
    snap.communication=M.buildCommunication(snap.eventTimeline)
    snap.serverLink=M.buildServerLink()
    local okM,mech=pcall(M.buildMechanics,snap.sourceLayer)
    snap.mechanics=okM and mech or {schema="RUM_MECHANICS_V1",status="error",message=tostring(mech):sub(1,160)}
    local okSM,sm=pcall(M.buildStaticModel,snap)
    snap.staticModel=okSM and sm or {schema="RUM_STATIC_MODEL_V1",status="error",message=tostring(sm):sub(1,160)}
    pcall(M.writeSuggestedRules,snap)
    snap.stateSeries=M.buildSeries()
    snap.remoteInventory=M.buildInventory(snap.remoteInvBase or {},snap.sourceLayer)
    snap.layers=M.buildLayers(snap)
    local okMo,modes=pcall(M.buildModes,snap)
    snap.modes=okMo and modes or {schema="RUM_SCAN_MODES_V1",status="error",message=tostring(modes):sub(1,160)}
    snap.commFrozen=true
end

function M.emitSourceText(texts,emit,pause,asJson,encode)
    texts=texts or {}
    if asJson then
        local batch,bytes={},0
        for i,t in ipairs(texts) do
            local row=(i==1 and "" or ",")..encode(t)
            batch[#batch+1]=row;bytes=bytes+#row
            if #batch>=20 or bytes>=256*1024 then emit(table.concat(batch));batch={};bytes=0;if pause then pause() end end
        end
        if #batch>0 then emit(table.concat(batch)) end
    else
        for _,t in ipairs(texts) do
            emit(("-- ==== [%s] %s | %d chars%s ====\n%s\n"):format(t.className,t.path,t.chars,t.truncated and " (cat bot)" or "",t.text))
            if pause then pause() end
        end
        if #texts==0 then emit("(khong co source text: che do SUMMARY, decompile khong co, hoac khong co script client)\n") end
    end
end

return M
end)()

