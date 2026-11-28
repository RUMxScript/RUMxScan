-- =====================================================================
-- V9.0: 12 HE THONG CHUYEN SAU (them vao RUM v8.8)
--  01 State Machine        02 Dependency Graph     03 Evidence Correlation
--  04 Advanced Playtest    05 Economy Analyzer     06 Progression Analyzer
--  07 Loop Analyzer        08 Rule Validation      09 Smart Data Filtering
--  10 Performance Profiler 11 Master Database V2   12 AI Report Generator
-- Nguyen tac: CHI doc du lieu da thu thap thu dong (state client, Remote da quan sat, su kien playtest).
-- Khong gui Remote, khong tu dong thao tac. Phan loai bang chung: FACT (quan sat truc tiep),
-- HYPOTHESIS (suy luan tu tuong quan), VERIFIED (khop dac ta do nha phat trien cung cap + du lieu PASS).
-- Dac ta tuy chon: RUM_Spec_<PlaceId>.json (schema RUM_SPEC_V1). Mau: RUM_Spec_example.json.
-- =====================================================================
local V9=(function()
local M={}
M.VERSION="9.0"
local HttpService=game:GetService("HttpService")
local RunService=game:GetService("RunService")
local utc=RUM.Util.utc
local function lastSeg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
local function tailN(p,n)
    local segs={}
    for s in tostring(p or ""):gmatch("[^%.]+") do segs[#segs+1]=s end
    return table.concat(segs,".",math.max(1,#segs-n+1))
end
local function capList(list,n) while #list>n do list[#list]=nil end return list end
local count=RUM.Util.count
local function sortedKeys(t) local k={};for x in pairs(t or {}) do k[#k+1]=x end;table.sort(k,function(a,b) return tostring(a)<tostring(b) end);return k end
local function median(list)
    if #list==0 then return nil end
    local c={}
    for i,v in ipairs(list) do c[i]=v end
    table.sort(c)
    return c[math.ceil(#c/2)]
end
local function r3(n) if type(n)~="number" or n~=n or n==math.huge or n==-math.huge then return n end return roundTo(n,3) end
local function low(s) return tostring(s or ""):lower() end
local function hasToken(name,tokens)
    local n=low(name)
    for _,t in ipairs(tokens) do if n:find(t,1,true) then return true end end
    return false
end
local function shortVal(v)
    if type(v)=="string" then return v:sub(1,120) end
    return v
end
local function argGroup(raw)
    local t=tostring(raw.argsText or ""):gsub("%-?%d+%.?%d*","#")
    return tostring(raw.method or "?").."("..t:sub(1,60)..")"
end

-- ======================= DAC TA (spec) =======================
M.spec={status="not_loaded"}
local function specDoc() return (M.spec.status=="ok") and M.spec.doc or nil end
function M.loadSpec()
    local fname="RUM_Spec_"..tostring(game.PlaceId)..".json"
    local raw,rerr=RUM.Storage.read(fname,1024*1024)
    if not raw then
        local map={fs_unavailable="reader_unavailable",not_found="no_spec_file",read_error="read_error",file_too_large="file_too_large"}
        M.spec={status=map[rerr] or "read_error",filename=fname};return M.spec
    end
    local okD,doc=pcall(function() return HttpService:JSONDecode(raw) end)
    if not okD or type(doc)~="table" then M.spec={status="invalid_json",filename=fname,error=tostring(doc):sub(1,160)};return M.spec end
    if doc.schema~="RUM_SPEC_V1" then M.spec={status="invalid_schema",filename=fname,note="Can schema=RUM_SPEC_V1"};return M.spec end
    local counts={}
    for _,k in ipairs({"systems","stateMachines","dependencies","resources","loops","rules"}) do
        counts[k]=type(doc[k])=="table" and #doc[k] or 0
    end
    M.spec={status="ok",filename=fname,doc=doc,loadedAtUtc=utc(),counts=counts}
    return M.spec
end
M.SPEC_EXAMPLE={
    schema="RUM_SPEC_V1",
    note="Vi du cho game trong cay. Khoa state dung ten nhu RUM ghi: leaderstats.<Ten>, PlayerAttr.<Ten>, CharAttr.<Ten>, Tools.names, Tools.count, Humanoid.Health, UI.<duong dan>.",
    systems={
        {id="Shop",remotes={"BuySeed"},keys={"leaderstats.Coins"}},
        {id="Farming",remotes={"PlantSeed","Harvest"},keys={"PlayerAttr.CropStage"}},
        {id="Upgrade",remotes={"UpgradePlot"}},
        {id="Expansion",remotes={"UnlockArea"}},
    },
    resources={{key="leaderstats.Coins",name="Coins",kind="currency"},{key="PlayerAttr.Wheat",name="Wheat",kind="item"}},
    progression={level="leaderstats.Level",xp="PlayerAttr.XP",milestones={{id="level_5",when={key="leaderstats.Level",gte=5}}}},
    stateMachines={
        {id="crop",name="Vong doi cay trong",states={
            {id="no_seed",when={all={{key="Tools.names",notContains="Seed"},{key="PlayerAttr.CropStage",eq=0}}}},
            {id="has_seed",when={key="Tools.names",contains="Seed"}},
            {id="planted",when={key="PlayerAttr.CropStage",eq=1}},
            {id="growing",when={key="PlayerAttr.CropStage",eq=2}},
            {id="harvestable",when={key="PlayerAttr.CropStage",eq=3}},
        },transitions={
            {from="no_seed",to="has_seed",via="BuySeed"},{from="has_seed",to="planted",via="PlantSeed"},
            {from="planted",to="growing"},{from="growing",to="harvestable"},{from="harvestable",to="no_seed",via="Harvest"},
        }},
    },
    dependencies={{from="Farming",to="Shop",via="leaderstats.Coins"},{from="Shop",to="Upgrade"},{from="Upgrade",to="Expansion"}},
    loops={{id="farm_loop",steps={"BuySeed","PlantSeed","Harvest","UpgradePlot"}}},
    rules={
        {id="seed_cost",type="remote",remote="BuySeed",expect={outcome="state_changed",changes={{key="leaderstats.Coins",delta=-10}}},minSamples=2},
        {id="harvest_reward",type="remote",remote="Harvest",requires={"seed_cost"},requiresState={machine="crop",state="harvestable"},expect={outcome="state_changed",changes={{key="leaderstats.Coins",min=1}}}},
        {id="coins_never_negative",type="invariant",key="leaderstats.Coins",min=0},
        {id="no_skip_growth",type="transition",machine="crop",from="planted",to="harvestable",allowed=false},
        {id="reach_level_5",type="milestone",milestone="level_5"},
        {id="seed_is_sink",type="economy",key="leaderstats.Coins",remote="BuySeed",direction="sink"},
    },
}
function M.writeSpecExample()
    if type(writefile)~="function" then return false,"writefile_unavailable" end
    local ok,data=pcall(function() return HttpService:JSONEncode(M.SPEC_EXAMPLE) end)
    if not ok then return false,"encode_error" end
    local okW,err=RUM.Storage.write("RUM_Spec_example.json",data)
    return okW,okW and "RUM_Spec_example.json" or tostring(err)
end
local function systemOfRemote(remotePath,cache)
    if cache and cache[remotePath] then return cache[remotePath][1],cache[remotePath][2] end
    local nm=lastSeg(remotePath)
    local res,declared=nm,false
    local doc=specDoc()
    if doc and type(doc.systems)=="table" then
        for _,s in ipairs(doc.systems) do
            if type(s)=="table" and type(s.remotes)=="table" then
                for _,r in ipairs(s.remotes) do
                    if type(r)=="string" and (r==nm or r==remotePath or tostring(remotePath):sub(-#r-1)=="."..r) then
                        res,declared=tostring(s.id or s.name or nm),true
                        break
                    end
                end
            end
            if declared then break end
        end
    end
    if cache then cache[remotePath]={res,declared} end
    return res,declared
end
local function evalPred(p,state)
    if type(p)~="table" then return false end
    if type(p.all)=="table" then
        for _,q in ipairs(p.all) do if not evalPred(q,state) then return false end end
        return true
    end
    if type(p.any)=="table" then
        for _,q in ipairs(p.any) do if evalPred(q,state) then return true end end
        return false
    end
    if type(p["not"])=="table" then return not evalPred(p["not"],state) end
    local v=state[p.key]
    if p.exists~=nil then return (v~=nil)==(p.exists==true) end
    if v==nil then return false end
    if p.eq~=nil and v~=p.eq then return false end
    if p.neq~=nil and v==p.neq then return false end
    if p.gt~=nil and not (type(v)=="number" and v>p.gt) then return false end
    if p.gte~=nil and not (type(v)=="number" and v>=p.gte) then return false end
    if p.lt~=nil and not (type(v)=="number" and v<p.lt) then return false end
    if p.lte~=nil and not (type(v)=="number" and v<=p.lte) then return false end
    if p.contains~=nil and not low(v):find(low(p.contains),1,true) then return false end
    if p.notContains~=nil and low(v):find(low(p.notContains),1,true) then return false end
    return true
end
local function predKeys(p,out)
    out=out or {}
    if type(p)~="table" then return out end
    if type(p.key)=="string" then out[p.key]=true end
    for _,f in ipairs({"all","any"}) do
        if type(p[f])=="table" then for _,q in ipairs(p[f]) do predKeys(q,out) end end
    end
    if type(p["not"])=="table" then predKeys(p["not"],out) end
    return out
end

-- ======================= BO THEO DOI STATE (nguon du lieu cho 01/05/06/08) =======================
-- Gan vao vong lay mau 1 giay cua V7 (khong tao vong lap moi). Ghi MOI thay doi (ca chuoi Tools.names),
-- keyframe day du moi 60 giay de tai dung trang thai bat ky luc nao.
local ST={log={},seq=0,dropped=0,keyframes={},keys={},current=nil,started=os.clock(),startedUnix=os.time(),ticks=0,lastKF=-1e9,changeTimes={},lastC=nil}
M.ST=ST
M.state=ST
local ST_CAP,ST_TRIM,KF_EVERY,KF_CAP,KF_KEYS=24000,3000,60,240,320
local function keyframe(c)
    local vals,n={},0
    for k,v in pairs(ST.current) do
        n=n+1
        if n>KF_KEYS then break end
        vals[k]=shortVal(v)
    end
    ST.keyframes[#ST.keyframes+1]={seq=ST.seq,c=c,unix=os.time(),values=vals}
    if #ST.keyframes>KF_CAP then table.remove(ST.keyframes,2) end
    ST.lastKF=c
end
function M.onTick(cur,_prev,c)
    c=c or os.clock()
    ST.ticks=ST.ticks+1
    ST.lastC=c
    if not ST.current then
        ST.current={}
        for k,v in pairs(cur) do ST.current[k]=v end
        keyframe(c)
        return
    end
    local act=ActionBus.last
    local ui=nil
    if act and c-act.c<=2.5 and c>=act.c then ui={kind=act.kind,path=tailN(act.path,3),label=act.label,age=r3(c-act.c)} end
    local function push(k,from,to)
        local times=ST.changeTimes[k]
        if not times then times={};ST.changeTimes[k]=times end
        times[#times+1]=c
        if #times>8 then table.remove(times,1) end
        local recent=0
        for _,tc in ipairs(times) do if c-tc<=8 then recent=recent+1 end end
        ST.seq=ST.seq+1
        ST.log[#ST.log+1]={seq=ST.seq,c=c,k=k,from=shortVal(from),to=shortVal(to),noisy=recent>=5 or nil,ui=ui}
        local ks=ST.keys[k]
        if not ks then ks={changes=0,distinct={},distinctN=0,firstC=c,numeric=type(to)=="number" or type(from)=="number",noisyTicks=0};ST.keys[k]=ks end
        ks.changes=ks.changes+1
        ks.lastC=c
        if recent>=5 then ks.noisyTicks=ks.noisyTicks+1 end
        for _,v in ipairs({from,to}) do
            if v~=nil then
                local sv=shortVal(v)
                if ks.distinct[sv]==nil and ks.distinctN<=16 then ks.distinct[sv]=true;ks.distinctN=ks.distinctN+1 end
                if type(v)=="number" then
                    if ks.min==nil or v<ks.min then ks.min=v end
                    if ks.max==nil or v>ks.max then ks.max=v end
                end
            end
        end
    end
    for k,v in pairs(cur) do
        local old=ST.current[k]
        if old~=v then push(k,old,v);ST.current[k]=v end
    end
    for k,old in pairs(ST.current) do
        if cur[k]==nil then push(k,old,nil);ST.current[k]=nil end
    end
    if #ST.log>ST_CAP then
        local keep={}
        table.move(ST.log,ST_TRIM+1,#ST.log,1,keep)
        ST.dropped=ST.dropped+ST_TRIM
        ST.log=keep
    end
    if c-ST.lastKF>=KF_EVERY then keyframe(c) end
end
-- Phat lai trang thai: onGroup(state,c,changes) duoc goi cho moi nhip co thay doi (state la ban sao dang cap nhat).
local function replay(onGroup,yield)
    local log=ST.log
    local firstSeq=log[1] and log[1].seq or (ST.seq+1)
    local kf=nil
    for _,k in ipairs(ST.keyframes) do
        if k.seq>=firstSeq-1 then kf=k;break end
    end
    if not kf then kf=ST.keyframes[#ST.keyframes] end
    if not kf then return false end
    local state={}
    for k,v in pairs(kf.values) do state[k]=v end
    onGroup(state,kf.c,{})
    local group,gc={},nil
    for i,e in ipairs(log) do
        if e.seq>kf.seq then
            if gc and e.c~=gc then onGroup(state,gc,group);group={} end
            gc=e.c
            state[e.k]=e.to
            group[#group+1]=e
        end
        if yield and i%3000==0 then yield() end
    end
    if gc and #group>0 then onGroup(state,gc,group) end
    return true
end

-- ======================= TIEN ICH DU LIEU REMOTE =======================
local function allCalls(db)
    local out,seen={}, {}
    local function add(x,scanId)
        local k=tostring(x.scanId or scanId).."|"..tostring(x.callIndex)
        if not seen[k] then seen[k]=true;out[#out+1]=x end
    end
    for _,x in ipairs(db and db.rawCalls or {}) do add(x,"?") end
    for _,x in ipairs(V7.comm.rawCalls or {}) do add(x,V7.comm.scanId) end
    table.sort(out,function(a,b)
        local ca,cb=a.clock or 0,b.clock or 0
        if ca~=cb then return ca<cb end
        return (a.callIndex or 0)<(b.callIndex or 0)
    end)
    return out
end
M.allCalls=allCalls
local diffCache=setmetatable({},{__mode="k"})
local function numDiffs(raw)
    local hit=diffCache[raw]
    if hit then return hit end
    local out={}
    diffCache[raw]=out
    for k,d in pairs(raw.stateDiff or {}) do
        if type(d)=="table" and type(d.before)=="number" and type(d.after)=="number" then out[#out+1]={key=k,delta=d.after-d.before,before=d.before,after=d.after} end
    end
    table.sort(out,function(a,b) return a.key<b.key end)
    return out
end
local function validCall(raw) return raw.observed==true and not raw.concurrentCalls end
local function makeCallIndex(calls)
    local clocks,idx={}, {}
    for _,raw in ipairs(calls) do
        if type(raw.clock)=="number" then clocks[#clocks+1]=raw.clock;idx[#idx+1]=raw end
    end
    local api={}
    function api.before(c,window)
        local lo,hi,best=1,#clocks,nil
        while lo<=hi do
            local mid=math.floor((lo+hi)/2)
            if clocks[mid]<=c then best=mid;lo=mid+1 else hi=mid-1 end
        end
        if best and c-clocks[best]<=window then return idx[best] end
        return nil
    end
    api.n=#clocks
    return api
end

-- ======================= 10. PERFORMANCE PROFILER =======================
local Stats=nil
pcall(function() Stats=game:GetService("Stats") end)
local PF={stages={},current=nil,scans={},reports={},fpsSeconds={},peakLuaKb=0,peakTotalMb=0,startedAt=os.clock(),frames=0,secAcc=0,secN=0}
M.prof=PF
local function luaKb() local ok,v=pcall(collectgarbage,"count");return ok and type(v)=="number" and v or nil end
local function totalMb()
    if not Stats then return nil end
    local ok,v=pcall(function() return Stats:GetTotalMemoryUsageMb() end)
    return ok and type(v)=="number" and v or nil
end
local function statProp(name)
    if not Stats then return nil end
    local ok,v=pcall(function() return Stats[name] end)
    return ok and type(v)=="number" and r3(v) or nil
end
pcall(function()
    on(RunService.Heartbeat,function(dt)
        PF.frames=PF.frames+1
        local st=PF.current
        if st then
            st.frames=st.frames+1
            st.dtSum=st.dtSum+dt
            if dt>st.maxDt then st.maxDt=dt end
            if dt>0.05 then st.hitches=st.hitches+1 end
        end
        PF.secAcc=PF.secAcc+dt
        PF.secN=PF.secN+1
        if PF.secAcc>=1 then
            PF.fpsSeconds[#PF.fpsSeconds+1]=roundTo(PF.secN/PF.secAcc,1)
            if #PF.fpsSeconds>600 then table.remove(PF.fpsSeconds,1) end
            PF.secAcc=0;PF.secN=0
            if #PF.fpsSeconds%2==0 then
                local k=luaKb();if k and k>PF.peakLuaKb then PF.peakLuaKb=k end
                local m=totalMb();if m and m>PF.peakTotalMb then PF.peakTotalMb=m end
            end
        end
    end)
end)
function M.profEnd()
    local st=PF.current
    if not st then return end
    PF.current=nil
    local c1=os.clock()
    st.seconds=r3(c1-st.c0)
    st.luaKbAfter=luaKb();st.totalMbAfter=totalMb()
    st.luaKbDelta=(st.luaKbAfter and st.luaKbBefore) and r3(st.luaKbAfter-st.luaKbBefore) or nil
    st.avgFps=st.dtSum>0 and roundTo(st.frames/st.dtSum,1) or nil
    st.minFps=st.maxDt>0 and roundTo(1/st.maxDt,1) or nil
    st.maxFrameMs=r3(st.maxDt*1000)
    st.dtSum=nil;st.maxDt=nil;st.c0=nil
    local list=PF.stages
    list[#list+1]=st
    if #list>300 then table.remove(list,1) end
    return st
end
function M.profStage(scope,name)
    M.profEnd()
    PF.current={scope=tostring(scope),stage=tostring(name),c0=os.clock(),startUtc=utc(),frames=0,dtSum=0,maxDt=0,hitches=0,luaKbBefore=luaKb(),totalMbBefore=totalMb()}
end
function M.profFinishScan(scope,extra)
    M.profEnd()
    local stages,total,hitch={},0,0
    for _,st in ipairs(PF.stages) do
        if st.scope==scope then stages[#stages+1]=st;total=total+(st.seconds or 0);hitch=hitch+(st.hitches or 0) end
    end
    local rec={scope=scope,totalSeconds=r3(total),stages=stages,hitchFramesOver50ms=hitch,extra=extra}
    PF.scans[#PF.scans+1]=rec
    if #PF.scans>20 then table.remove(PF.scans,1) end
    return rec
end
function M.profReport(kind,bytes,files)
    PF.reports[#PF.reports+1]={kind=tostring(kind),bytes=bytes,files=files,utc=utc()}
    if #PF.reports>40 then table.remove(PF.reports,1) end
end
function M.missedEvents(db)
    local c=V7.comm
    local ml=V7.modlog
    local rec=V7.rec and V7.rec.recorder
    local recStats=rec and rec.stats and rec.stats() or nil
    local pt=db and db.playtest
    local segDrops={byTotalLimit=0,perInstanceLimit=0,perClassLimit=0,otherPlayerCharacters=0}
    for _,sg in ipairs(pt and pt.segments or {}) do
        for k,v in pairs(sg.dropped or {}) do if type(v)=="number" then segDrops[k]=(segDrops[k] or 0)+v end end
    end
    return {
        remoteRawCallsDroppedCurrentSegment=c.rawDropped,remoteRawIncomingDroppedCurrentSegment=c.rawInDropped,
        remoteEventsDroppedCurrentSegment=c.dropped,remoteCallsNotObserved=c.unobserved,stateSeriesKeysDropped=c.seriesDropped,
        moduleCallsDropped=ml.dropped,moduleCallsNoisySkipped=ml.noisySkipped,
        masterRawDropped=db and db.counters.rawDropped,masterRawIncomingDropped=db and db.counters.rawIncomingDropped,
        playtestDroppedAllSegments=segDrops,activeRecorderDropped=recStats and recStats.dropped or nil,
        stateTrackerTrimmed=ST.dropped,
        note="Bo dem bo sot do gioi han (cap) - khong phai loi game. Remote 'not observed' = khong do duoc ket qua do gioi han tan suat quan sat."}
end
function M.profileReport(db)
    local fps=PF.fpsSeconds
    local sum,mn=0,nil
    for _,v in ipairs(fps) do sum=sum+v;if not mn or v<mn then mn=v end end
    local okStudio,isStudio=pcall(function() return RunService:IsStudio() end)
    return {schema="RUM_PERF_PROFILE_V1",environment={studio=okStudio and isStudio or false,uptimeSeconds=r3(os.clock()-PF.startedAt)},
        now={luaHeapKb=r3(luaKb()),totalMemoryMb=r3(totalMb()),heartbeatTimeMs=statProp("HeartbeatTimeMs"),physicsStepTimeMs=statProp("PhysicsStepTimeMs"),instanceCount=statProp("InstanceCount"),
            fpsLast60s=#fps>0 and roundTo(sum/#fps,1) or nil,fpsMinRecorded=mn},
        peaks={luaHeapKb=r3(PF.peakLuaKb),totalMemoryMb=r3(PF.peakTotalMb)},
        scans=PF.scans,recentStages=(function() local o={};for i=math.max(1,#PF.stages-40),#PF.stages do o[#o+1]=PF.stages[i] end;return o end)(),
        reports=PF.reports,missedEvents=M.missedEvents(db),
        note="seconds = thoi gian thuc (os.clock) cua luong scanner, gom ca thoi gian nhuong (task.wait); KHONG phai CPU thuan. luaHeapKb = collectgarbage('count') toan bo Lua heap cua client (khong rieng scanner). FPS do bang Heartbeat trong luc giai doan chay; hitch = khung hinh >50ms."}
end

-- ======================= 04. ADVANCED PLAYTEST RECORDER =======================
local PT={current=nil,sessions={},sessionSeq=0}
M.playtest=PT
function M.ptStart(r,name)
    PT.sessionSeq=PT.sessionSeq+1
    local nm=tostring(name or ""):gsub("^%s+",""):gsub("%s+$","")
    if nm=="" then nm=("Playtest %02d"):format(PT.sessionSeq) end
    PT.current={name=nm:sub(1,60),startedAtUnix=os.time(),startedAtUtc=utc(),base=r.startedAt,recorder=r,markers={},phases={{name="Pha 1",t=0}},dropTimeline={},rawAtStart=#V7.comm.rawCalls,scanIdAtStart=V7.comm.scanId}
    local cur=PT.current
    task.spawn(function()
        while PT.current==cur and not closed do
            task.wait(10)
            if PT.current~=cur then break end
            local okS,s=pcall(r.stats)
            if okS and type(s)=="table" then
                local d=s.dropped or {}
                cur.dropTimeline[#cur.dropTimeline+1]={t=r3(os.clock()-cur.base),events=s.count,dropped=(d.byTotalLimit or 0)+(d.perInstanceLimit or 0)+(d.perClassLimit or 0)}
                if #cur.dropTimeline>720 then table.remove(cur.dropTimeline,1) end
            end
        end
    end)
    return cur
end
function M.ptMarker(label)
    local cur=PT.current
    if not cur then return false,"Chua bat ghi (REC)." end
    if #cur.markers>=300 then return false,"Da du 300 moc." end
    local t=r3(os.clock()-cur.base)
    local lb=tostring(label or ""):sub(1,80)
    if lb=="" then lb=("Moc %d"):format(#cur.markers+1) end
    cur.markers[#cur.markers+1]={t=t,label=lb,utc=utc(),rawCallsSoFar=#V7.comm.rawCalls,phase=cur.phases[#cur.phases].name}
    return true,("%s @ %.1fs"):format(lb,t)
end
function M.ptPhase(name)
    local cur=PT.current
    if not cur then return false,"Chua bat ghi (REC)." end
    if #cur.phases>=50 then return false,"Da du 50 pha." end
    local nm=tostring(name or ""):sub(1,60)
    if nm=="" then nm=("Pha %d"):format(#cur.phases+1) end
    local t=r3(os.clock()-cur.base)
    cur.phases[#cur.phases+1]={name=nm,t=t}
    return true,("%s @ %.1fs"):format(nm,t)
end
function M.ptStatus()
    local cur=PT.current
    if not cur then return nil end
    return {name=cur.name,markers=#cur.markers,phase=cur.phases[#cur.phases].name,phases=#cur.phases,elapsed=os.clock()-cur.base}
end
local INTERACT={promptTriggered=true,buttonActivated=true,toolActivated=true,toolEquipped=true,toolUnequipped=true}
function M.ptStop(seg,rep,db)
    local cur=PT.current
    PT.current=nil
    if not cur or type(seg)~="table" then return nil end
    local ev=seg.events or {}
    local phases={}
    for i,p in ipairs(cur.phases) do
        phases[i]={name=p.name,startT=p.t,endT=(cur.phases[i+1] and cur.phases[i+1].t) or r3(seg.elapsedSeconds or 0),events=0,interactions=0,byKind={},topObjects={}}
    end
    local function phaseOf(t)
        for i=#phases,1,-1 do if t>=phases[i].startT then return phases[i] end end
        return phases[1]
    end
    local objCount={}
    for _,e in ipairs(ev) do
        local p=phaseOf(e.t or 0)
        p.events=p.events+1
        p.byKind[e.kind]=(p.byKind[e.kind] or 0)+1
        if INTERACT[e.kind] then p.interactions=p.interactions+1 end
        local oc=objCount[p]
        if not oc then oc={};objCount[p]=oc end
        local key=tailN(e.path,3)
        oc[key]=(oc[key] or 0)+1
    end
    for _,p in ipairs(phases) do
        local list={}
        for k,n in pairs(objCount[p] or {}) do list[#list+1]={object=k,events=n} end
        table.sort(list,function(a,b) if a.events~=b.events then return a.events>b.events end return a.object<b.object end)
        p.topObjects=capList(list,8)
        p.durationSeconds=r3(math.max(0,p.endT-p.startT))
    end
    -- su kien quanh moc (+-3s) va raw call gan moc
    local markers={}
    for _,m in ipairs(cur.markers) do
        local near,kinds=0,{}
        -- su kien duoc ghi theo thu tu thoi gian: tim nhi phan diem bat dau cua so
        local lo,hi,first=1,#ev,#ev+1
        while lo<=hi do
            local mid=math.floor((lo+hi)/2)
            if (ev[mid].t or 0)>=m.t-3 then first=mid;hi=mid-1 else lo=mid+1 end
        end
        for i=first,#ev do
            local e=ev[i]
            if (e.t or 0)>m.t+3 then break end
            near=near+1;kinds[e.kind]=(kinds[e.kind] or 0)+1
        end
        markers[#markers+1]={t=m.t,label=m.label,phase=m.phase,utc=m.utc,eventsWithin3s=near,kindsWithin3s=kinds}
    end
    -- thong ke bo sot
    local d=seg.dropped or {}
    local droppedTotal=(d.byTotalLimit or 0)+(d.perInstanceLimit or 0)+(d.perClassLimit or 0)
    local perMinute={}
    local prevDrop=0
    for _,pnt in ipairs(cur.dropTimeline) do
        local minute=math.floor(pnt.t/60)+1
        perMinute[minute]=(perMinute[minute] or 0)+math.max(0,pnt.dropped-prevDrop)
        prevDrop=pnt.dropped
    end
    local pm={}
    for i=1,math.max(0,math.floor((seg.elapsedSeconds or 0)/60)+1) do pm[i]=perMinute[i] or 0 end
    local session={sessionName=cur.name,segment=rep and rep.segment,startedAtUtc=cur.startedAtUtc,elapsedSeconds=r3(seg.elapsedSeconds),
        events=#ev,eventsOmittedByMasterCap=rep and rep.omitted or 0,
        missedEvents={total=droppedTotal,byReason=d,dropRate=(#ev+droppedTotal)>0 and r3(droppedTotal/(#ev+droppedTotal)) or 0,perMinute=pm,
            watchSkipped=seg.watched and seg.watched.skippedByWatchCap or 0,highFrequencyObjects=seg.highFrequencyObjects},
        phases=phases,markers=markers,remoteRawCallsDuringSession=math.max(0,#V7.comm.rawCalls-((V7.comm.scanId==cur.scanIdAtStart) and cur.rawAtStart or 0)),
        note="t = giay ke tu luc bat REC. Su kien gan moc khong chung minh nhan qua. dropRate = bo/(ghi+bo)."}
    PT.sessions[#PT.sessions+1]=session
    if #PT.sessions>40 then table.remove(PT.sessions,1) end
    if db and db.playtest and rep and rep.segment then
        db.playtest.sessions=db.playtest.sessions or {}
        db.playtest.sessions[#db.playtest.sessions+1]=session
        local sg=db.playtest.segments[rep.segment]
        if sg then sg.sessionName=cur.name;sg.markers=markers;sg.phases=phases end
    end
    return session
end

-- ======================= 09. SMART DATA FILTERING =======================
local ASSET={MeshPart=true,SpecialMesh=true,Decal=true,Texture=true,Sound=true,Animation=true,SurfaceAppearance=true,FileMesh=true,ImageLabel=false,Shirt=true,Pants=true,ShirtGraphic=true,Accessory=true,Clothing=true,MaterialVariant=true,Sky=true,VideoFrame=false}
local EFFECT={ParticleEmitter=true,Beam=true,Trail=true,PointLight=true,SpotLight=true,SurfaceLight=true,Fire=true,Smoke=true,Sparkles=true,Highlight=true,Explosion=true,
    BloomEffect=true,BlurEffect=true,ColorCorrectionEffect=true,SunRaysEffect=true,DepthOfFieldEffect=true,Atmosphere=true,Clouds=true,SelectionBox=true,BillboardGui=false,
    Tween=true,SoundGroup=true,EqualizerSoundEffect=true,ReverbSoundEffect=true,ChorusSoundEffect=true,DistortionSoundEffect=true,EchoSoundEffect=true,PitchShiftSoundEffect=true}
local SYSTEMC={Script=true,LocalScript=true,Camera=true,Terrain=true,Animator=true,Attachment=true,Weld=true,WeldConstraint=true,Motor6D=true,
    HingeConstraint=true,RopeConstraint=true,BallSocketConstraint=true,AlignPosition=true,AlignOrientation=true,LinearVelocity=true,AngularVelocity=true,
    BodyVelocity=true,BodyGyro=true,BodyPosition=true,Folder=true,Configuration=false,PackageLink=true,AnimationController=true,KeyframeSequence=true,Keyframe=true,Pose=true,
    HumanoidDescription=true,BodyColors=true,PlayerScripts=true,StarterPlayerScripts=true,StarterCharacterScripts=true}
local GAMEPLAY={RemoteEvent=true,RemoteFunction=true,UnreliableRemoteEvent=true,BindableEvent=true,BindableFunction=true,ProximityPrompt=true,ClickDetector=true,
    Tool=true,HopperBin=true,Humanoid=true,SpawnLocation=true,Team=true,Configuration=true,ModuleScript=true,Backpack=true,Seat=true,VehicleSeat=true,DragDetector=true}
local GAMEPLAY_TOKENS={"coin","cash","gold","gem","money","level","xp","exp","quest","seed","crop","plant","harvest","shop","upgrade","rebirth","inventory","reward","pet","egg","stage","zone","unlock","plot","craft","ore","fish","stat","health","energy","stamina","damage"}
local function classifyRecord(r)
    local cls=r.className or ""
    if r.category=="Remote" or GAMEPLAY[cls] then return "GameplayState" end
    if r.category=="Value" then return "GameplayState" end
    if tostring(r.path):find("leaderstats",1,true) then return "GameplayState" end
    if r.attributes and hasToken(r.name,GAMEPLAY_TOKENS) then return "GameplayState" end
    if EFFECT[cls] then return "Effect" end
    if r.category=="GUI" or cls:sub(1,2)=="UI" or cls=="ScreenGui" or cls=="BillboardGui" or cls=="SurfaceGui" then return "Interface" end
    if ASSET[cls] then return "Asset" end
    if SYSTEMC[cls] or r.category=="Script" then return "System" end
    if r.attributes then return "GameplayState" end
    if cls=="Part" or cls=="WedgePart" or cls=="CornerWedgePart" or cls=="TrussPart" or cls=="UnionOperation" or cls=="IntersectOperation" or cls=="NegateOperation" or cls=="Model" then return "World" end
    return "System"
end
M.classifyRecord=classifyRecord
local VALUE_SCORE={GameplayState=1.0,Interface=0.5,System=0.35,World=0.15,Asset=0.1,Effect=0.05}
function M.buildFilter(snap,db,yield)
    local buckets={}
    for b in pairs(VALUE_SCORE) do buckets[b]={records=0,byClass={}} end
    local gameplay={}
    local recs=(snap and snap.records) or {}
    for i,r in ipairs(recs) do
        if r.scope~="RobloxCore" then
            local b=classifyRecord(r)
            local bk=buckets[b]
            bk.records=bk.records+1
            bk.byClass[r.className]=(bk.byClass[r.className] or 0)+1
            if b=="GameplayState" and #gameplay<400 then
                gameplay[#gameplay+1]={path=r.path,className=r.className,value=r.properties and shortVal(r.properties.Value) or nil,attributes=r.attributes}
            end
        end
        if yield and i%4000==0 then yield() end
    end
    local out={}
    local total=0
    for b,bk in pairs(buckets) do
        total=total+bk.records
        local cls={}
        for c,n in pairs(bk.byClass) do cls[#cls+1]={className=c,count=n} end
        table.sort(cls,function(a,c) if a.count~=c.count then return a.count>c.count end return a.className<c.className end)
        out[#out+1]={bucket=b,analysisValue=VALUE_SCORE[b],records=bk.records,topClasses=capList(cls,10)}
    end
    table.sort(out,function(a,b) return a.analysisValue>b.analysisValue end)
    -- loc su kien playtest: nhieu do hoa vs su kien gameplay
    local evBuckets,evTotal={}, 0
    local function evBucket(e)
        if INTERACT[e.kind] or e.kind=="promptShown" or e.kind=="humanoidState" or e.kind=="characterAdded" then return "GameplayState" end
        local b=classifyRecord({className=e.className,path=e.path,name=lastSeg(e.path),category=(e.className=="ScreenGui" and "GUI") or nil})
        if e.kind=="attribute" then return "GameplayState" end
        return b
    end
    local pt=db and db.playtest
    for _,sg in ipairs(pt and pt.segments or {}) do
        for i,e in ipairs(sg.events or {}) do
            local b=evBucket(e)
            evBuckets[b]=(evBuckets[b] or 0)+1
            evTotal=evTotal+1
            if yield and i%5000==0 then yield() end
        end
    end
    for _,e in ipairs((snap and snap.eventTimeline and snap.eventTimeline.events) or {}) do
        local b=evBucket(e)
        evBuckets[b]=(evBuckets[b] or 0)+1
        evTotal=evTotal+1
    end
    local noise=(evBuckets.Effect or 0)+(evBuckets.Asset or 0)+(evBuckets.World or 0)
    local stateKeys={gameplay=0,ui=0,noisy=0}
    for k,ks in pairs(ST.keys) do
        if ks.noisyTicks>=3 then stateKeys.noisy=stateKeys.noisy+1
        elseif k:sub(1,3)=="UI." then stateKeys.ui=stateKeys.ui+1
        else stateKeys.gameplay=stateKeys.gameplay+1 end
    end
    return {schema="RUM_SMART_FILTER_V1",basisRecords=#recs,classifiedRecords=total,buckets=out,
        gameplayStateSample=gameplay,
        events={total=evTotal,byBucket=evBuckets,lowValueShare=evTotal>0 and r3(noise/evTotal) or 0},
        stateKeys=stateKeys,
        legend={GameplayState="Remote/Value/Tool/Prompt/Humanoid/leaderstats/thuoc tinh co ten gameplay",Interface="GUI",Effect="hieu ung hinh/tieng",Asset="mesh/texture/sound/quan ao",System="script, rang buoc vat ly, cau truc",World="hinh hoc ban do"},
        note="Phan loai theo ClassName/ten (heuristic). analysisValue la trong so uu tien cho bao cao AI, khong phai do quan trong that cua game."}
end

-- ======================= 01. GAMEPLAY STATE MACHINE =======================
local CAUSE_WINDOW=2.5
function M.buildStateMachines(calls,yield)
    local idx=makeCallIndex(calls)
    local doc=specDoc()
    local out={declared={},auto={}}
    local function causeOf(c)
        local raw=idx.before(c,CAUSE_WINDOW)
        if raw then return {remote=tailN(raw.remote,2),args=tostring(raw.argsText or ""):sub(1,60),gapSeconds=r3(c-raw.clock),evidence="HYPOTHESIS",basis="call_within_2.5s_before"} end
        return nil
    end
    -- (a) theo dac ta
    if doc and type(doc.stateMachines)=="table" then
        for mi,sm in ipairs(doc.stateMachines) do
            if mi>20 then break end
            if type(sm)=="table" and type(sm.states)=="table" then
                local declared,keys={}, {}
                for _,tr in ipairs(sm.transitions or {}) do if type(tr)=="table" then declared[tostring(tr.from).."->"..tostring(tr.to)]=tr end end
                for _,s in ipairs(sm.states) do if type(s)=="table" then predKeys(s.when,keys) end end
                local missingKeys={}
                for k in pairs(keys) do if not ST.keys[k] and (not ST.current or ST.current[k]==nil) then missingKeys[#missingKeys+1]=k end end
                table.sort(missingKeys)
                local cur,curT=nil,nil
                local visits,timeIn,trans,seq={}, {}, {}, {}
                replay(function(state,c,_changes)
                    local sid="__unknown"
                    for _,s in ipairs(sm.states) do
                        if type(s)=="table" and evalPred(s.when,state) then sid=tostring(s.id);break end
                    end
                    if sid~=cur then
                        if cur then
                            timeIn[cur]=(timeIn[cur] or 0)+(c-curT)
                            local key=cur.."->"..sid
                            local tr=trans[key]
                            if not tr then tr={from=cur,to=sid,count=0,causes={},firstT=r3(c-ST.started)};trans[key]=tr end
                            tr.count=tr.count+1
                            local cz=causeOf(c)
                            if cz and #tr.causes<4 then tr.causes[#tr.causes+1]=cz end
                            if #seq<200 then seq[#seq+1]={t=r3(c-ST.started),from=cur,to=sid} end
                        end
                        visits[sid]=(visits[sid] or 0)+1
                        cur,curT=sid,c
                    end
                end,yield)
                if cur and ST.lastC then timeIn[cur]=(timeIn[cur] or 0)+math.max(0,ST.lastC-curT) end
                local tlist={}
                for key,tr in pairs(trans) do
                    local d=declared[key]
                    tr.status=d and "VERIFIED" or ((tr.from=="__unknown" or tr.to=="__unknown") and "UNKNOWN_STATE" or "UNDECLARED")
                    tr.expectedVia=d and d.via or nil
                    if d and d.via then
                        local viaOk=false
                        for _,cz in ipairs(tr.causes) do if lastSeg(cz.remote)==tostring(d.via) then viaOk=true end end
                        tr.viaMatched=viaOk
                    end
                    tlist[#tlist+1]=tr
                end
                for key,d in pairs(declared) do
                    if not trans[key] then tlist[#tlist+1]={from=tostring(d.from),to=tostring(d.to),count=0,status="NO_DATA",expectedVia=d.via} end
                end
                table.sort(tlist,function(a,b) if a.count~=b.count then return a.count>b.count end return (a.from..a.to)<(b.from..b.to) end)
                local states={}
                for _,s in ipairs(sm.states) do
                    if type(s)=="table" then
                        local sid=tostring(s.id)
                        states[#states+1]={id=sid,reached=(visits[sid] or 0)>0,visits=visits[sid] or 0,secondsIn=r3(timeIn[sid] or 0)}
                    end
                end
                local undeclared=0
                for _,tr in ipairs(tlist) do if tr.status=="UNDECLARED" then undeclared=undeclared+1 end end
                out.declared[#out.declared+1]={id=tostring(sm.id or ("machine_"..mi)),name=sm.name,source="spec",states=states,transitions=tlist,
                    unknownStateSeconds=r3(timeIn["__unknown"] or 0),undeclaredTransitions=undeclared,keysNotCaptured=#missingKeys>0 and missingKeys or nil,timeline=seq,
                    status=(#missingKeys>0 and "keys_missing") or (count(trans)==0 and "no_transitions_observed") or (undeclared>0 and "has_undeclared_transitions" or "consistent_with_spec")}
            end
        end
    end
    -- (b) tu dong: khoa co it gia tri phan biet (trang thai roi rac)
    local cands={}
    for k,ks in pairs(ST.keys) do
        if ks.changes>=2 and ks.distinctN>=2 and ks.distinctN<=8 and ks.noisyTicks<2 and k:sub(1,9)~="Humanoid." then
            cands[#cands+1]={k=k,ks=ks}
        end
    end
    table.sort(cands,function(a,b) if a.ks.changes~=b.ks.changes then return a.ks.changes>b.ks.changes end return a.k<b.k end)
    capList(cands,15)
    local want={}
    for _,cd in ipairs(cands) do want[cd.k]={states={},trans={}} end
    for i,e in ipairs(ST.log) do
        local w=want[e.k]
        if w then
            local f,t=tostring(e.from),tostring(e.to)
            w.states[f]=(w.states[f] or 0)+1
            w.states[t]=(w.states[t] or 0)+1
            local key=f.."->"..t
            local tr=w.trans[key]
            if not tr then tr={from=f,to=t,count=0,causes={},uiActions={}};w.trans[key]=tr end
            tr.count=tr.count+1
            local cz=causeOf(e.c)
            if cz and #tr.causes<3 then tr.causes[#tr.causes+1]=cz end
            if e.ui and #tr.uiActions<3 then tr.uiActions[#tr.uiActions+1]=e.ui end
        end
        if yield and i%4000==0 then yield() end
    end
    for _,cd in ipairs(cands) do
        local w=want[cd.k]
        local tl={}
        for _,tr in pairs(w.trans) do tl[#tl+1]=tr end
        table.sort(tl,function(a,b) if a.count~=b.count then return a.count>b.count end return (a.from..a.to)<(b.from..b.to) end)
        local states={}
        for s in pairs(w.states) do states[#states+1]=s end
        table.sort(states)
        out.auto[#out.auto+1]={key=cd.k,states=states,transitions=capList(tl,12),changes=cd.ks.changes,evidence="FACT (gia tri) + HYPOTHESIS (nguyen nhan)"}
    end
    out.schema="RUM_STATE_MACHINE_V1"
    out.specStatus=M.spec.status
    out.trackedKeys=count(ST.keys)
    out.logEntries=#ST.log
    out.note="declared: dung theo stateMachines trong spec; VERIFIED = buoc chuyen co trong spec va da quan sat; UNDECLARED = quan sat duoc nhung spec khong khai bao (co the la loi hoac spec thieu); NO_DATA = spec khai bao nhung chua quan sat. auto: khoa co <=8 gia tri phan biet; nguyen nhan la goi Remote gan nhat trong 2.5s truoc (tuong quan, khong phai nhan qua)."
    return out
end

-- ======================= 05. GAMEPLAY ECONOMY ANALYZER =======================
local CURRENCY_TOKENS={"coin","cash","gold","gem","money","diamond","token","credit","point","buck","crystal","shard","ticket","star","soul","essence","wood","stone","ore","wheat","seed","fish","food"}
local function resourceKeys(calls)
    local doc=specDoc()
    local list,seen={}, {}
    if doc and type(doc.resources)=="table" then
        for _,r in ipairs(doc.resources) do
            if type(r)=="table" and type(r.key)=="string" and not seen[r.key] then seen[r.key]=true;list[#list+1]={key=r.key,name=r.name,kind=r.kind,declared=true} end
        end
    end
    local activity={}
    for _,raw in ipairs(calls) do
        for _,d in ipairs(numDiffs(raw)) do activity[d.key]=(activity[d.key] or 0)+1 end
    end
    for k,ks in pairs(ST.keys) do
        if ks.numeric and ks.noisyTicks<3 then activity[k]=(activity[k] or 0)+ks.changes end
    end
    local auto={}
    for k,n in pairs(activity) do
        if not seen[k] and k:sub(1,9)~="Humanoid." and k~="Tools.count" then
            local score=n+(hasToken(k,CURRENCY_TOKENS) and 1000 or 0)+(k:sub(1,11)=="leaderstats" and 500 or 0)-(k:sub(1,3)=="UI." and 400 or 0)
            auto[#auto+1]={key=k,score=score}
        end
    end
    table.sort(auto,function(a,b) if a.score~=b.score then return a.score>b.score end return a.key<b.key end)
    for _,a in ipairs(auto) do
        if #list>=25 then break end
        if a.score>=2 then list[#list+1]={key=a.key,declared=false,kind=hasToken(a.key,CURRENCY_TOKENS) and "currency_candidate" or "numeric_state"} end
    end
    return list
end
function M.buildEconomy(calls,yield)
    local res=resourceKeys(calls)
    local idx=makeCallIndex(calls)
    local spanSec=math.max(1,(ST.lastC or os.clock())-ST.started)
    local resources={}
    local conv={}
    for ri,rk in ipairs(res) do
        local K=rk.key
        local faucets,sinks,priceCat,rewardCat={}, {}, {}, {}
        local earned,spent,changes=0,0,0
        for _,raw in ipairs(calls) do
            if validCall(raw) then
                for _,d in ipairs(numDiffs(raw)) do
                    if d.key==K and d.delta~=0 then
                        changes=changes+1
                        local nm=tailN(raw.remote,2)
                        local grp=argGroup(raw)
                        local t=d.delta>0 and faucets or sinks
                        local e=t[nm]
                        if not e then e={remote=nm,total=0,count=0,min=d.delta,max=d.delta};t[nm]=e end
                        e.total=e.total+d.delta;e.count=e.count+1
                        if d.delta<e.min then e.min=d.delta end
                        if d.delta>e.max then e.max=d.delta end
                        local cat=d.delta>0 and rewardCat or priceCat
                        local ck=nm.."|"..grp
                        local p=cat[ck]
                        if not p then p={remote=nm,args=grp,values={},n=0};cat[ck]=p end
                        p.n=p.n+1
                        if #p.values<20 then p.values[#p.values+1]=d.delta end
                        if d.delta>0 then earned=earned+d.delta else spent=spent-d.delta end
                    end
                end
            end
        end
        -- thay doi thu dong (khong co goi Remote nao trong 2.5s truoc)
        local passiveUp,passiveDown,passiveN=0,0,0
        for i,e in ipairs(ST.log) do
            if e.k==K and type(e.from)=="number" and type(e.to)=="number" and not idx.before(e.c,CAUSE_WINDOW) then
                local dl=e.to-e.from
                passiveN=passiveN+1
                if dl>0 then passiveUp=passiveUp+dl else passiveDown=passiveDown-dl end
            end
            if yield and i%5000==0 then yield() end
        end
        local function listOf(t)
            local l={}
            for _,e in pairs(t) do e.total=r3(e.total);e.avg=r3(e.total/e.count);l[#l+1]=e end
            table.sort(l,function(a,b) if math.abs(a.total)~=math.abs(b.total) then return math.abs(a.total)>math.abs(b.total) end return a.remote<b.remote end)
            return capList(l,8)
        end
        local function catalog(cat)
            local l={}
            for _,p in pairs(cat) do
                local mn,mx=math.huge,-math.huge
                for _,v in ipairs(p.values) do if v<mn then mn=v end;if v>mx then mx=v end end
                l[#l+1]={remote=p.remote,args=p.args,samples=p.n,value=(mn==mx) and r3(mn) or nil,min=r3(mn),max=r3(mx),constant=(mn==mx and p.n>=2) or nil,
                    evidence=(mn==mx and p.n>=3) and "consistent_observed" or "observed"}
            end
            table.sort(l,function(a,b) if a.samples~=b.samples then return a.samples>b.samples end return a.remote<b.remote end)
            return capList(l,12)
        end
        local earnTotal=earned+passiveUp
        local spendTotal=spent+passiveDown
        local minutes=spanSec/60
        local earnPerMin=earnTotal/minutes
        local prices=catalog(priceCat)
        for _,p in ipairs(prices) do
            if p.value and earnPerMin>0 then p.minutesToAffordAtObservedRate=r3(-p.value/earnPerMin) end
        end
        local flags={}
        if changes+passiveN<5 then flags[#flags+1]="insufficient_data" end
        if earnTotal>0 and spendTotal==0 then flags[#flags+1]="no_sink_observed" end
        if spendTotal>0 and earnTotal==0 then flags[#flags+1]="no_faucet_observed" end
        if earnTotal>0 and spendTotal/earnTotal>1.2 then flags[#flags+1]="net_drain" end
        if earnTotal>0 and spendTotal>0 and spendTotal/earnTotal<0.2 then flags[#flags+1]="accumulating_low_spend" end
        for _,rw in ipairs(catalog(rewardCat)) do if rw.samples>=3 and not rw.value then flags[#flags+1]="variable_reward:"..rw.remote;break end end
        resources[#resources+1]={key=K,name=rk.name,kind=rk.kind,declared=rk.declared,
            faucets=listOf(faucets),sinks=listOf(sinks),passive={gained=r3(passiveUp),lost=r3(passiveDown),changes=passiveN,evidence="FACT gia tri, HYPOTHESIS 'thu dong' (khong co goi Remote trong 2.5s)"},
            totals={earned=r3(earnTotal),spent=r3(spendTotal),net=r3(earnTotal-spendTotal)},
            ratesPerMinute={earn=r3(earnPerMin),spend=r3(spendTotal/minutes),net=r3((earnTotal-spendTotal)/minutes)},
            sinkToFaucetRatio=earnTotal>0 and r3(spendTotal/earnTotal) or nil,
            priceCatalog=prices,rewardCatalog=catalog(rewardCat),flags=flags,
            currentValue=ST.current and shortVal(ST.current[K]) or nil}
        if yield and ri%3==0 then yield() end
    end
    -- ty gia quy doi: 1 lan goi giam A va tang B
    for _,raw in ipairs(calls) do
        if validCall(raw) then
            local ds=numDiffs(raw)
            local dec,inc={}, {}
            for _,d in ipairs(ds) do if d.delta<0 then dec[#dec+1]=d elseif d.delta>0 then inc[#inc+1]=d end end
            if #dec>=1 and #inc>=1 then
                for _,a in ipairs(dec) do
                    for _,b in ipairs(inc) do
                        if a.key~=b.key and b.key:sub(1,9)~="Humanoid." then
                            local key=tailN(raw.remote,2).."|"..a.key.."->"..b.key
                            local cv=conv[key]
                            if not cv then cv={remote=tailN(raw.remote,2),pay=a.key,get=b.key,n=0,ratios={}};conv[key]=cv end
                            cv.n=cv.n+1
                            if #cv.ratios<20 then cv.ratios[#cv.ratios+1]=b.delta/(-a.delta) end
                        end
                    end
                end
            end
        end
    end
    local convList={}
    for _,cv in pairs(conv) do
        convList[#convList+1]={remote=cv.remote,pay=cv.pay,get=cv.get,samples=cv.n,medianRate=r3(median(cv.ratios)),note="don vi 'get' nhan duoc tren 1 don vi 'pay'"}
    end
    table.sort(convList,function(a,b) if a.samples~=b.samples then return a.samples>b.samples end return a.remote<b.remote end)
    return {schema="RUM_ECONOMY_V1",observedMinutes=r3(spanSec/60),resources=resources,conversions=capList(convList,20),
        specResources=specDoc() and type(specDoc().resources)=="table" or false,
        note="Chi tinh tu goi Remote DA QUAN SAT (observed, khong bi nhieu boi goi dong thoi) va state client. faucet = nguon tang, sink = nguon giam. Ti le tinh tren thoi gian scanner chay, khong phai thoi gian choi thuc te. Delta am/duong khong tu dong la chi phi/phan thuong neu game hien thi so khac voi gia tri that."}
end

-- ======================= 06. PROGRESSION ANALYZER =======================
local LEVEL_TOKENS={"level","lvl","rank","tier","stage","rebirth","prestige","ascen","wave","world","zone","area"}
local XP_TOKENS={"xp","exp","experience"}
local QUEST_TOKENS={"quest","mission","objective","task","achievement","badge"}
function M.buildProgression(calls,econ,yield)
    local doc=specDoc()
    local prog=(doc and type(doc.progression)=="table") and doc.progression or {}
    local idx=makeCallIndex(calls)
    local levelKeys,xpKeys,questKeys={}, {}, {}
    local function addKey(list,k) for _,x in ipairs(list) do if x==k then return end end list[#list+1]=k end
    if type(prog.level)=="string" then addKey(levelKeys,prog.level) end
    if type(prog.xp)=="string" then addKey(xpKeys,prog.xp) end
    for k,ks in pairs(ST.keys) do
        if ks.numeric and ks.noisyTicks<3 and k:sub(1,3)~="UI." then
            local nm=lastSeg(k)
            if hasToken(nm,XP_TOKENS) then addKey(xpKeys,k)
            elseif hasToken(nm,LEVEL_TOKENS) then addKey(levelKeys,k)
            elseif hasToken(nm,QUEST_TOKENS) then addKey(questKeys,k) end
        end
    end
    local tracks={}
    local levelUps={}
    local function trackKey(k,role)
        local ups,downs,events,values={}, {}, 0, {}
        for _,e in ipairs(ST.log) do
            if e.k==k and type(e.to)=="number" then
                events=events+1
                if type(e.from)=="number" then
                    if e.to>e.from then
                        local raw=idx.before(e.c,CAUSE_WINDOW)
                        ups[#ups+1]={t=r3(e.c-ST.started),from=e.from,to=e.to,cause=raw and tailN(raw.remote,2) or "passive_or_unknown"}
                    elseif e.to<e.from then
                        downs[#downs+1]={t=r3(e.c-ST.started),from=e.from,to=e.to}
                    end
                end
                if #values<200 then values[#values+1]={t=r3(e.c-ST.started),v=e.to} end
            end
        end
        local gaps={}
        for i=2,#ups do gaps[#gaps+1]=ups[i].t-ups[i-1].t end
        local srcs={}
        for _,u in ipairs(ups) do srcs[u.cause]=(srcs[u.cause] or 0)+(u.to-u.from) end
        local srcList={}
        for s,v in pairs(srcs) do srcList[#srcList+1]={source=s,gained=r3(v)} end
        table.sort(srcList,function(a,b) return a.gained>b.gained end)
        local ks=ST.keys[k] or {}
        return {key=k,role=role,changes=events,increases=#ups,decreases=#downs,min=ks.min,max=ks.max,current=ST.current and shortVal(ST.current[k]) or nil,
            medianSecondsBetweenIncreases=r3(median(gaps)),sources=capList(srcList,8),increaseLog=capList(ups,40),resets=capList(downs,20),
            hourlyRate=#ups>0 and r3(#ups/math.max(1/60,((ST.lastC or os.clock())-ST.started)/3600)) or 0},ups
    end
    for _,k in ipairs(levelKeys) do
        local t,ups=trackKey(k,"level")
        tracks[#tracks+1]=t
        for _,u in ipairs(ups) do levelUps[#levelUps+1]={key=k,t=u.t,to=u.to} end
    end
    for _,k in ipairs(xpKeys) do
        local t=trackKey(k,"xp")
        -- XP can cho moi cap: gia tri XP truoc khi bi reset (giam) gan thoi diem len cap
        local req={}
        for _,rs in ipairs(t.resets) do
            for _,lu in ipairs(levelUps) do
                if math.abs(lu.t-rs.t)<=3 then req[#req+1]={levelReached=lu.to,xpBeforeReset=rs.from,levelKey=lu.key};break end
            end
        end
        t.xpPerLevelObserved=req
        t.xpPerLevelNote="xpBeforeReset = XP luc reset ngay quanh lan len cap (+-3s); co the la nguong cap hoac du thua."
        tracks[#tracks+1]=t
    end
    for _,k in ipairs(questKeys) do tracks[#tracks+1]=(trackKey(k,"quest")) end
    if yield then yield() end
    -- mo khoa: cong cu moi, khoa moi xuat hien, UI/prompt bat len gan luc len cap
    local unlocks={}
    for _,e in ipairs(ST.log) do
        if e.k=="Tools.names" and type(e.to)=="string" then
            local before={}
            for nm in tostring(e.from or ""):gmatch("[^,]+") do before[nm]=true end
            for nm in e.to:gmatch("[^,]+") do
                if not before[nm] and #unlocks<200 then unlocks[#unlocks+1]={t=r3(e.c-ST.started),kind="tool_acquired",item=nm} end
            end
        elseif e.from==nil and e.to~=nil and e.c-ST.started>5 and e.k:sub(1,3)~="UI." and #unlocks<200 then
            unlocks[#unlocks+1]={t=r3(e.c-ST.started),kind="new_state_key",item=e.k,value=e.to}
        end
    end
    for _,ss in ipairs(PT.sessions) do
        for _,m in ipairs(ss.markers or {}) do
            if low(m.label):find("unlock",1,true) or low(m.label):find("mo khoa",1,true) then unlocks[#unlocks+1]={t=m.t,kind="tester_marker",item=m.label,session=ss.sessionName} end
        end
    end
    for _,u in ipairs(unlocks) do
        for _,lu in ipairs(levelUps) do
            if math.abs(lu.t-u.t)<=5 then u.nearLevelUp={key=lu.key,level=lu.to};u.evidence="HYPOTHESIS: mo khoa gan len cap";break end
        end
        u.evidence=u.evidence or "FACT: xuat hien"
    end
    -- moc (spec)
    local milestones={}
    if type(prog.milestones)=="table" then
        for _,ms in ipairs(prog.milestones) do
            if type(ms)=="table" then
                local reachedAt=nil
                replay(function(state,c) if not reachedAt and evalPred(ms.when,state) then reachedAt=c end end)
                local keys={}
                for k in pairs(predKeys(ms.when)) do keys[#keys+1]=k end
                local captured=true
                for _,k in ipairs(keys) do if not ST.keys[k] and (not ST.current or ST.current[k]==nil) then captured=false end end
                milestones[#milestones+1]={id=tostring(ms.id),reached=reachedAt~=nil,atSeconds=reachedAt and r3(reachedAt-ST.started) or nil,keysCaptured=captured,
                    verdict=reachedAt and "REACHED" or (captured and "NOT_REACHED_YET" or "UNVERIFIABLE")}
            end
        end
    end
    -- nang cap: Remote ten upgrade + hieu ung
    local upgrades={}
    for _,raw in ipairs(calls) do
        if validCall(raw) and hasToken(lastSeg(raw.remote),{"upgrade","enhance","improve","levelup","rankup","rebirth","prestige","evolve"}) then
            local nm=tailN(raw.remote,2)
            local u=upgrades[nm]
            if not u then u={remote=nm,calls=0,effects={}};upgrades[nm]=u end
            u.calls=u.calls+1
            for _,d in ipairs(numDiffs(raw)) do
                local ef=u.effects[d.key]
                if not ef then ef={n=0,sum=0};u.effects[d.key]=ef end
                ef.n=ef.n+1;ef.sum=ef.sum+d.delta
            end
        end
    end
    local upList={}
    for _,u in pairs(upgrades) do
        local ef={}
        for k,e in pairs(u.effects) do ef[#ef+1]={key=k,avgDelta=r3(e.sum/e.n),samples=e.n} end
        table.sort(ef,function(a,b) return a.key<b.key end)
        upList[#upList+1]={remote=u.remote,calls=u.calls,effects=ef}
    end
    table.sort(upList,function(a,b) return a.calls>b.calls end)
    return {schema="RUM_PROGRESSION_V1",levelKeys=levelKeys,xpKeys=xpKeys,questKeys=questKeys,tracks=tracks,
        unlocks=capList(unlocks,120),milestones=milestones,upgrades=capList(upList,15),
        specProgression=next(prog)~=nil,
        note="Khoa level/xp tu spec hoac tu ten (heuristic). Nguon tang = goi Remote gan nhat trong 2.5s (HYPOTHESIS). Mo khoa = cong cu/khoa state moi xuat hien; 'gan len cap' la tuong quan thoi gian."}
end

-- ======================= 07. GAMEPLAY LOOP ANALYZER =======================
local EXPAND_TOKENS={"unlock","expand","zone","plot","area","world","teleport","portal","island","land","door","gate"}
local UPGRADE_TOKENS={"upgrade","enhance","improve","rebirth","prestige","evolve","levelup","rankup"}
local COLLECT_TOKENS={"collect","harvest","gather","mine","pickup","loot","catch","claim","farm","chop"}
local PRODUCE_TOKENS={"craft","cook","smelt","forge","produce","plant","brew","build","make"}
local CONSUME_TOKENS={"buy","purchase","eat","use","consume","sell","spend","feed"}
function M.buildLoops(calls,econ,prog,yield)
    local sysCache={}
    local resKeys={}
    for _,r in ipairs(econ and econ.resources or {}) do resKeys[r.key]=true end
    local progKeys={}
    for _,k in ipairs(prog and prog.levelKeys or {}) do progKeys[k]=true end
    for _,k in ipairs(prog and prog.xpKeys or {}) do progKeys[k]=true end
    local nodes={}
    local seqLabels={}
    for i,raw in ipairs(calls) do
        local sys=systemOfRemote(raw.remote,sysCache)
        local n=nodes[sys]
        if not n then n={system=sys,calls=0,observed=0,inc={},dec={},remotes={}};nodes[sys]=n end
        n.calls=n.calls+1
        n.remotes[lastSeg(raw.remote)]=true
        if validCall(raw) then
            n.observed=n.observed+1
            for _,d in ipairs(numDiffs(raw)) do
                if d.delta>0 then n.inc[d.key]=(n.inc[d.key] or 0)+1 else n.dec[d.key]=(n.dec[d.key] or 0)+1 end
            end
        end
        seqLabels[#seqLabels+1]={sys=sys,c=raw.clock}
        if yield and i%4000==0 then yield() end
    end
    local function roleOf(n)
        local names=table.concat(sortedKeys(n.remotes)," ").." "..n.system
        local incR,decR,incP=0,0,0
        for k in pairs(n.inc) do if progKeys[k] then incP=incP+1 elseif not k:find("^Humanoid") then incR=incR+1 end end
        for k in pairs(n.dec) do if not k:find("^Humanoid") then decR=decR+1 end end
        if hasToken(names,EXPAND_TOKENS) then return "Expand","name" end
        if hasToken(names,UPGRADE_TOKENS) or (incP>0 and decR>0) then return "Upgrade",incP>0 and "effects" or "name" end
        if decR>0 and incR>0 then return "Produce","effects" end
        if incR>0 and decR==0 then return "Collect","effects" end
        if decR>0 and incR==0 then return "Consume","effects" end
        if hasToken(names,COLLECT_TOKENS) then return "Collect","name" end
        if hasToken(names,PRODUCE_TOKENS) then return "Produce","name" end
        if hasToken(names,CONSUME_TOKENS) then return "Consume","name" end
        return "Other","none"
    end
    local nodeList={}
    for _,n in pairs(nodes) do
        local role,basis=roleOf(n)
        n.role=role;n.roleBasis=basis
        nodeList[#nodeList+1]={system=n.system,role=role,roleBasis=basis,calls=n.calls,observed=n.observed,
            increases=sortedKeys(n.inc),decreases=sortedKeys(n.dec)}
    end
    table.sort(nodeList,function(a,b) if a.calls~=b.calls then return a.calls>b.calls end return a.system<b.system end)
    -- chuoi da gop lap lien tiep, canh trong 30s
    local collapsed={}
    for _,s in ipairs(seqLabels) do
        local last=collapsed[#collapsed]
        if not last or last.sys~=s.sys then collapsed[#collapsed+1]={sys=s.sys,c=s.c} else last.c=s.c end
    end
    local edges,adj={}, {}
    for i=2,#collapsed do
        local a,b=collapsed[i-1],collapsed[i]
        if a.c and b.c and b.c-a.c<=30 then
            local key=a.sys.."\1"..b.sys
            edges[key]=(edges[key] or 0)+1
            adj[a.sys]=adj[a.sys] or {}
            adj[a.sys][b.sys]=edges[key]
        end
    end
    -- tim chu trinh don (do dai 2..6), canh >=2 lan
    local cycles,seenCyc={}, {}
    local starts=sortedKeys(adj)
    local budget=20000
    for _,s in ipairs(starts) do
        local path={s}
        local onPath={[s]=true}
        local function dfs(u,depth)
            budget=budget-1
            if budget<=0 or #cycles>=40 then return end
            for _,v in ipairs(sortedKeys(adj[u] or {})) do
                local w=adj[u][v]
                if w>=2 then
                    if v==s and depth>=2 then
                        local minW=math.huge
                        for i=1,#path do
                            local a,b=path[i],path[i%#path+1]
                            local ew=(adj[a] and adj[a][b]) or 0
                            if ew<minW then minW=ew end
                        end
                        local rot,best=nil,nil
                        for i=1,#path do
                            local r={}
                            for j=0,#path-1 do r[#r+1]=path[(i+j-1)%#path+1] end
                            local key=table.concat(r,"\1")
                            if not best or key<best then best=key;rot=r end
                        end
                        if not seenCyc[best] then seenCyc[best]=true;cycles[#cycles+1]={steps=rot,minEdgeCount=minW} end
                    elseif not onPath[v] and depth<6 then
                        onPath[v]=true;path[#path+1]=v
                        dfs(v,depth+1)
                        path[#path]=nil;onPath[v]=nil
                    end
                end
            end
        end
        dfs(s,1)
        if budget<=0 then break end
    end
    -- dem so vong hoan chinh theo thu tu trong chuoi
    local function iterations(steps)
        local n,pos=0,1
        local startIdx={}
        for i,cs in ipairs(collapsed) do
            if cs.sys==steps[pos] then
                if pos==1 then startIdx[#startIdx+1]=i end
                pos=pos+1
                if pos>#steps then n=n+1;pos=1 end
            elseif cs.sys==steps[1] then pos=2
            end
        end
        return n
    end
    local roleOfSys={}
    for _,nl in ipairs(nodeList) do roleOfSys[nl.system]=nl.role end
    for _,cy in ipairs(cycles) do
        cy.roles={}
        for i,s in ipairs(cy.steps) do cy.roles[i]=roleOfSys[s] or "Other" end
        cy.completedIterations=iterations(cy.steps)
        local has={}
        for _,r in ipairs(cy.roles) do has[r]=true end
        cy.pattern=table.concat(cy.roles," -> ")
        cy.isCoreLoopCandidate=(has.Collect or has.Produce) and (has.Consume or has.Upgrade) or false
        cy.evidence="HYPOTHESIS (thu tu goi lap lai >=2 lan trong 30s)"
    end
    table.sort(cycles,function(a,b)
        if a.isCoreLoopCandidate~=b.isCoreLoopCandidate then return a.isCoreLoopCandidate end
        if a.completedIterations~=b.completedIterations then return a.completedIterations>b.completedIterations end
        return a.minEdgeCount>b.minEdgeCount
    end)
    capList(cycles,15)
    -- doi chieu vong lap khai bao
    local declared={}
    local doc=specDoc()
    if doc and type(doc.loops)=="table" then
        for _,lp in ipairs(doc.loops) do
            if type(lp)=="table" and type(lp.steps)=="table" then
                local steps={}
                for i,st in ipairs(lp.steps) do steps[i]=systemOfRemote(tostring(st),sysCache) end
                local stepStatus={}
                local allSeen,allEdges=true,true
                for i,st in ipairs(steps) do
                    local seen=nodes[st]~=nil
                    if not seen then allSeen=false end
                    local nxt=steps[i%#steps+1]
                    local ew=(adj[st] and adj[st][nxt]) or 0
                    if ew==0 then allEdges=false end
                    stepStatus[#stepStatus+1]={step=tostring(lp.steps[i]),system=st,observed=seen,toNextObserved=ew}
                end
                local iters=allSeen and iterations(steps) or 0
                declared[#declared+1]={id=tostring(lp.id),steps=stepStatus,completedIterations=iters,
                    status=(allSeen and allEdges and iters>=1) and "VERIFIED" or (allSeen and "PARTIAL" or "NOT_OBSERVED")}
            end
        end
    end
    local edgeList={}
    for key,w in pairs(edges) do
        local a,b=key:match("^(.-)\1(.*)$")
        edgeList[#edgeList+1]={from=a,to=b,count=w}
    end
    table.sort(edgeList,function(a,b) if a.count~=b.count then return a.count>b.count end return a.from<b.from end)
    return {schema="RUM_LOOPS_V1",nodes=capList(nodeList,40),transitions=capList(edgeList,60),detectedLoops=cycles,declaredLoops=declared,
        roleLegend={Collect="chi tang tai nguyen",Produce="giam A tang B (che bien)",Consume="chi giam",Upgrade="tang khoa tien trinh / ten nang cap",Expand="ten mo rong/khu vuc",Other="chua ro"},
        note="Vai tro suy tu hieu ung state quan sat duoc hoac tu ten (roleBasis). Vong lap = chu trinh trong do thi goi lien tiep (<=30s). VERIFIED chi khi vong khai bao trong spec co du cac buoc, du canh va >=1 vong hoan chinh."}
end

-- ======================= 02. GAMEPLAY DEPENDENCY GRAPH =======================
function M.buildDependencyGraph(calls,econ,prog,loops,snap)
    local sysCache={}
    local nodes,edges={}, {}
    local function node(id,kind)
        local n=nodes[id]
        if not n then n={id=id,kind=kind};nodes[id]=n end
        return n
    end
    local function edge(from,to,etype,label,countN,evidence)
        local key=from.."\1"..to.."\1"..etype
        local e=edges[key]
        if not e then e={from=from,to=to,type=etype,label=label,count=0,evidence=evidence};edges[key]=e end
        e.count=e.count+(countN or 1)
        return e
    end
    -- (1) dong tai nguyen: he thong tao K -> K -> he thong tieu K (chi goi hop le), co kiem thu tu thoi gian
    local firstProd={}
    local resSet={}
    for _,r in ipairs(econ and econ.resources or {}) do resSet[r.key]=true end
    for _,raw in ipairs(calls) do
        if validCall(raw) then
            local sys=systemOfRemote(raw.remote,sysCache)
            node(sys,"system")
            for _,d in ipairs(numDiffs(raw)) do
                if resSet[d.key] then
                    node("res:"..d.key,"resource")
                    if d.delta>0 then
                        edge(sys,"res:"..d.key,"produces",d.key,1,"FACT")
                        if not firstProd[d.key] or (raw.clock or 0)<firstProd[d.key] then firstProd[d.key]=raw.clock or 0 end
                    else
                        local e=edge("res:"..d.key,sys,"consumed_by",d.key,1,"FACT")
                        if firstProd[d.key] and (raw.clock or 0)>=firstProd[d.key] then e.orderedAfterProduction=true end
                    end
                end
            end
        end
    end
    -- (2) mo khoa gan len cap
    for _,u in ipairs(prog and prog.unlocks or {}) do
        if u.nearLevelUp then
            node("res:"..u.nearLevelUp.key,"resource")
            node("unlock:"..tostring(u.item),"unlock")
            edge("res:"..u.nearLevelUp.key,"unlock:"..tostring(u.item),"unlocks_near",tostring(u.nearLevelUp.level),1,"HYPOTHESIS")
        end
    end
    -- (3) chuoi goi lap lai (tu do thi vong lap)
    for _,t in ipairs(loops and loops.transitions or {}) do
        if t.count>=3 then node(t.from,"system");node(t.to,"system");edge(t.from,t.to,"followed_by",nil,t.count,"HYPOTHESIS") end
    end
    -- (4) phu thuoc khai bao trong spec
    local doc=specDoc()
    local declaredN=0
    if doc and type(doc.dependencies)=="table" then
        for _,dp in ipairs(doc.dependencies) do
            if type(dp)=="table" and dp.from and dp.to then
                declaredN=declaredN+1
                local a,b=tostring(dp.from),tostring(dp.to)
                node(a,"system");node(b,"system")
                local e=edge(a,b,"declared",dp.via and tostring(dp.via) or nil,0,"DECLARED")
                e.declared=true
                -- xac minh: co duong quan sat a -> (res) -> b hoac a -> b
                local ok=false
                for _,x in pairs(edges) do
                    if not x.declared and x.from==a and x.to==b then ok=true end
                    if not x.declared and x.from==a and x.type=="produces" then
                        for _,y in pairs(edges) do if y.from==x.to and y.to==b and y.type=="consumed_by" then ok=true end end
                    end
                end
                e.status=ok and "VERIFIED" or "DECLARED_NO_DATA"
            end
        end
    end
    local list={}
    for _,e in pairs(edges) do
        if not e.status then e.status=(declaredN>0) and "OBSERVED_UNDECLARED" or "OBSERVED" end
        if e.type=="consumed_by" and not e.orderedAfterProduction then e.note="tieu thu truoc lan san xuat dau tien quan sat duoc (co the tu so du ban dau)" end
        list[#list+1]=e
    end
    table.sort(list,function(a,b) if a.count~=b.count then return a.count>b.count end return (a.from..a.to)<(b.from..b.to) end)
    capList(list,150)
    -- chuoi phu thuoc dai nhat (DFS gioi han)
    local out={}
    for _,e in ipairs(list) do
        if e.type~="followed_by" then
            out[e.from]=out[e.from] or {}
            out[e.from][#out[e.from]+1]=e.to
        end
    end
    local chains={}
    local budget=8000
    local function dfs(path,seen)
        budget=budget-1
        if budget<=0 then return end
        local last=path[#path]
        local nx=out[last]
        local extended=false
        if nx and #path<8 then
            for _,v in ipairs(nx) do
                if not seen[v] then
                    extended=true
                    seen[v]=true;path[#path+1]=v
                    dfs(path,seen)
                    path[#path]=nil;seen[v]=nil
                end
            end
        end
        if not extended and #path>=3 then
            local c={}
            for i,x in ipairs(path) do c[i]=x end
            chains[#chains+1]=c
        end
    end
    for _,k in ipairs(sortedKeys(out)) do
        if nodes[k] and nodes[k].kind=="system" then dfs({k},{[k]=true}) end
        if budget<=0 then break end
    end
    table.sort(chains,function(a,b) if #a~=#b then return #a>#b end return table.concat(a)<table.concat(b) end)
    local chainOut={}
    for i=1,math.min(12,#chains) do chainOut[i]=table.concat(chains[i]," -> ") end
    local nodeList={}
    for _,n in pairs(nodes) do nodeList[#nodeList+1]=n end
    table.sort(nodeList,function(a,b) if a.kind~=b.kind then return a.kind<b.kind end return a.id<b.id end)
    local sm=snap and snap.staticModel
    return {schema="RUM_DEPENDENCY_GRAPH_V1",nodes=capList(nodeList,120),edgeList=list,chains=chainOut,declaredDependencies=declaredN,
        staticRequireGraph=sm and sm.moduleGraph and {resolvedByName=sm.moduleGraph.resolvedByName,hubs=sm.moduleGraph.hubs} or nil,
        legend={produces="he thong lam tang tai nguyen (FACT tu stateDiff)",consumed_by="tai nguyen bi he thong lam giam (FACT)",unlocks_near="mo khoa gan len cap (HYPOTHESIS)",followed_by="goi lien tiep >=3 lan (HYPOTHESIS)",declared="phu thuoc trong spec; VERIFIED neu co duong quan sat tuong ung"},
        note="Do thi xay tu dac ta + su kien kiem thu HOP LE (goi Remote da quan sat ket qua, khong bi goi dong thoi gay nhieu). Ten node he thong lay tu spec.systems, neu khong co thi la ten Remote."}
end

-- ======================= 08. RULE VALIDATION ENGINE =======================
local function checkExpect(raw,exp,tol)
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
        local found=false
        for _,nt in ipairs(raw.notices or {}) do if low(nt.text):find(low(exp.noticeContains),1,true) then found=true;break end end
        if not found then return "notice_missing: "..exp.noticeContains end
    end
    if type(exp.serverEvent)=="string" then
        local found=false
        for _,rsp in ipairs(raw.responses or {}) do if lastSeg(rsp.remote)==exp.serverEvent or rsp.remote==exp.serverEvent then found=true;break end end
        if not found then return "server_event_missing: "..exp.serverEvent end
    end
    return nil
end
local function remoteMatches(raw,rule)
    local suffix="."..tostring(rule.remote)
    local m=(raw.remoteId==rule.remote) or (raw.remote==rule.remote) or (tostring(raw.remote):sub(-#suffix)==suffix)
    if m and rule.method and raw.method~=rule.method then m=false end
    if m and type(rule.argMatch)=="table" then
        for k,want in pairs(rule.argMatch) do
            local v=raw.args and raw.args.values and raw.args.values[tostring(k)]
            if v~=want then m=false;break end
        end
    end
    return m
end
function M.validateRules(calls,sm,prog,econ)
    local doc=specDoc()
    local results,byId={}, {}
    local hookOk=not tostring(V7.comm.hook or ""):find("unavailable")
    local function keyCaptured(k) return ST.keys[k]~=nil or (ST.current and ST.current[k]~=nil) end
    local machines={}
    for _,m in ipairs(sm and sm.declared or {}) do machines[m.id]=m end
    local milestones={}
    for _,m in ipairs(prog and prog.milestones or {}) do milestones[m.id]=m end
    local function evalRule(rule)
        local id=tostring(rule.id or "?"):sub(1,80)
        local rtype=rule.type or (rule.remote and "remote") or "unknown"
        local r={id=id,type=rtype,source="spec",verdict="NO DATA",reasons={},samples=0}
        if rtype=="remote" then
            if type(rule.remote)~="string" or type(rule.expect)~="table" then r.verdict="UNVERIFIABLE";r.reasons[1]="invalid_rule";return r end
            local tol=tonumber(rule.tolerance) or 0
            local matched,verified,passed,failed=0,0,0,0
            local fails={}
            for _,raw in ipairs(calls) do
                if remoteMatches(raw,rule) then
                    matched=matched+1
                    if raw.observed and not raw.concurrentCalls then
                        verified=verified+1
                        local why=checkExpect(raw,rule.expect,tol)
                        if why then failed=failed+1;if #fails<6 then fails[#fails+1]={t=raw.t,scanId=raw.scanId,args=raw.argsText,reason=why} end
                        else passed=passed+1 end
                    end
                end
            end
            r.samples=verified;r.matchedCalls=matched;r.passed=passed;r.failed=failed;r.failures=#fails>0 and fails or nil
            local missingKeys={}
            for _,c in ipairs(type(rule.expect.changes)=="table" and rule.expect.changes or {}) do
                if type(c)=="table" and type(c.key)=="string" and not keyCaptured(c.key) then missingKeys[#missingKeys+1]=c.key end
            end
            if matched==0 then
                if not hookOk then r.verdict="UNVERIFIABLE";r.reasons[#r.reasons+1]="no_outgoing_hook" else r.verdict="NO DATA";r.reasons[#r.reasons+1]="action_not_performed" end
            elseif verified==0 then r.verdict="UNVERIFIABLE";r.reasons[#r.reasons+1]="calls_not_observed_or_confounded"
            elseif failed>0 then
                if #missingKeys>0 and failed==verified then r.verdict="UNVERIFIABLE";r.reasons[#r.reasons+1]="state_key_not_captured: "..table.concat(missingKeys,",")
                else r.verdict="FAIL" end
            elseif passed>=(tonumber(rule.minSamples) or 1) then r.verdict="PASS"
            else r.verdict="UNVERIFIABLE";r.reasons[#r.reasons+1]="insufficient_samples" end
        elseif rtype=="invariant" then
            local k=rule.key
            if type(k)~="string" then r.verdict="UNVERIFIABLE";r.reasons[1]="invalid_rule";return r end
            if not keyCaptured(k) then r.verdict="UNVERIFIABLE";r.reasons[1]="state_key_not_captured";return r end
            local n,viol=0,{}
            local function check(v,t)
                if type(v)~="number" and (rule.min or rule.max) then return end
                n=n+1
                local bad=(rule.min~=nil and v<rule.min) or (rule.max~=nil and v>rule.max) or (rule.eq~=nil and v~=rule.eq)
                if bad and #viol<6 then viol[#viol+1]={t=t,value=v} end
            end
            for _,kf in ipairs(ST.keyframes) do if kf.values[k]~=nil then check(kf.values[k],r3(kf.c-ST.started)) end end
            for _,e in ipairs(ST.log) do if e.k==k and e.to~=nil then check(e.to,r3(e.c-ST.started)) end end
            r.samples=n;r.violations=#viol>0 and viol or nil
            r.verdict=(#viol>0 and "FAIL") or (n>=(tonumber(rule.minSamples) or 2) and "PASS") or "NO DATA"
            if r.verdict=="NO DATA" then r.reasons[1]="too_few_values_observed" end
        elseif rtype=="transition" then
            local m=machines[tostring(rule.machine)]
            if not m then r.verdict="UNVERIFIABLE";r.reasons[1]="machine_not_in_spec_or_not_evaluated";return r end
            if m.keysNotCaptured then r.verdict="UNVERIFIABLE";r.reasons[1]="machine_keys_not_captured";return r end
            local seenT,fromSeen=nil,0
            for _,tr in ipairs(m.transitions or {}) do
                if tr.from==tostring(rule.from) then fromSeen=fromSeen+(tr.count or 0) end
                if tr.from==tostring(rule.from) and tr.to==tostring(rule.to) and (tr.count or 0)>0 then seenT=tr end
            end
            r.samples=fromSeen
            if rule.allowed==false then
                if seenT then r.verdict="FAIL";r.reasons[1]=("forbidden_transition_observed x%d"):format(seenT.count)
                elseif fromSeen>0 then r.verdict="PASS"
                else r.verdict="NO DATA";r.reasons[1]="from_state_never_left" end
            else
                if seenT then r.verdict="PASS" else r.verdict="NO DATA";r.reasons[1]="transition_not_observed" end
            end
        elseif rtype=="milestone" then
            local ms=milestones[tostring(rule.milestone)]
            if not ms then r.verdict="UNVERIFIABLE";r.reasons[1]="milestone_not_in_spec";return r end
            if ms.verdict=="REACHED" then r.verdict="PASS";r.samples=1
            elseif ms.verdict=="UNVERIFIABLE" then r.verdict="UNVERIFIABLE";r.reasons[1]="milestone_keys_not_captured"
            else r.verdict="NO DATA";r.reasons[1]="not_reached_in_session" end
        elseif rtype=="economy" then
            local res=nil
            for _,x in ipairs(econ and econ.resources or {}) do if x.key==rule.key then res=x end end
            if not res then r.verdict=keyCaptured(tostring(rule.key)) and "NO DATA" or "UNVERIFIABLE";r.reasons[1]="resource_not_analyzed";return r end
            local list=(rule.direction=="source") and res.faucets or res.sinks
            local other=(rule.direction=="source") and res.sinks or res.faucets
            local found,wrong=nil,nil
            for _,f in ipairs(list or {}) do if lastSeg(f.remote)==tostring(rule.remote) then found=f end end
            for _,f in ipairs(other or {}) do if lastSeg(f.remote)==tostring(rule.remote) then wrong=f end end
            if wrong then r.verdict="FAIL";r.reasons[1]="observed_opposite_direction";r.samples=wrong.count
            elseif found then r.verdict="PASS";r.samples=found.count
            else r.verdict="NO DATA";r.reasons[1]="no_observed_change_from_remote" end
        else
            r.verdict="UNVERIFIABLE";r.reasons[1]="unknown_rule_type"
        end
        return r
    end
    local rules={}
    if doc and type(doc.rules)=="table" then
        for i,rule in ipairs(doc.rules) do
            if i>300 then break end
            if type(rule)=="table" then rules[#rules+1]=rule end
        end
    end
    for _,rule in ipairs(rules) do
        local okE,r=pcall(evalRule,rule)
        if not okE then r={id=tostring(rule.id),verdict="UNVERIFIABLE",reasons={"evaluation_error: "..tostring(r):sub(1,100)}} end
        r.rule=rule
        results[#results+1]=r
        byId[r.id]=r
    end
    -- BLOCKED: dieu kien tien quyet (rule khac / trang thai) chua dat va rule khong co du lieu
    local stateReached={}
    for _,m in ipairs(sm and sm.declared or {}) do
        for _,s in ipairs(m.states or {}) do if s.reached then stateReached[m.id.."|"..s.id]=true end end
    end
    for _=1,3 do
        for _,r in ipairs(results) do
            local rule=r.rule
            local blockers={}
            if type(rule.requires)=="table" then
                for _,dep in ipairs(rule.requires) do
                    local d=byId[tostring(dep)]
                    if not d then blockers[#blockers+1]="missing_rule:"..tostring(dep)
                    elseif d.verdict~="PASS" then blockers[#blockers+1]=tostring(dep).."="..d.verdict end
                end
            end
            if type(rule.requiresState)=="table" then
                local key=tostring(rule.requiresState.machine).."|"..tostring(rule.requiresState.state)
                if not stateReached[key] then blockers[#blockers+1]="state_not_reached:"..key end
            end
            if #blockers>0 then
                r.blockedBy=blockers
                if r.verdict=="NO DATA" or r.verdict=="BLOCKED" then r.verdict="BLOCKED" end
            end
        end
    end
    -- rule cu RUM_Rules_<PlaceId>.json (V7) - doi sang 5 nhan
    local legacy=V7.validateRules()
    local map={pass="PASS",fail="FAIL",no_data="NO DATA",unverifiable="UNVERIFIABLE",insufficient_samples="UNVERIFIABLE",invalid_rule="UNVERIFIABLE",evaluation_error="UNVERIFIABLE"}
    for _,lr in ipairs(legacy.rules or {}) do
        results[#results+1]={id=lr.id,type="remote",source="RUM_Rules_v1 (phan doan hien tai)",verdict=map[lr.verdict] or "UNVERIFIABLE",samples=lr.verified,passed=lr.passed,failed=lr.failed,failures=lr.failures,
            reasons=(lr.verdict=="insufficient_samples") and {"insufficient_samples"} or {}}
    end
    local summary={PASS=0,FAIL=0,["NO DATA"]=0,BLOCKED=0,UNVERIFIABLE=0}
    for _,r in ipairs(results) do
        summary[r.verdict]=(summary[r.verdict] or 0)+1
        r.rule=nil
        if #(r.reasons or {})==0 then r.reasons=nil end
    end
    return {schema="RUM_RULE_VALIDATION_V2",specStatus=M.spec.status,legacyRulesStatus=legacy.status,summary=summary,results=results,
        legend={PASS="du mau va tat ca khop dac ta",FAIL="co mau trai dac ta",["NO DATA"]="hanh dong/trang thai chua xay ra trong phien",BLOCKED="chua kiem duoc vi dieu kien tien quyet (requires/requiresState) chua dat",UNVERIFIABLE="co du lieu nhung khong do duoc (khong quan sat duoc ket qua, khoa state khong ghi duoc, thieu hook, it mau)"},
        note="Remote rule tinh tren TOAN BO goi da hop nhat (Master + phan doan hien tai), chi goi hop le (observed, khong bi goi dong thoi). Day la doi chieu voi du lieu client, khong chung minh logic server."}
end

-- ======================= 03. EVIDENCE CORRELATION ENGINE =======================
function M.buildEvidence(calls,rv,mechanics,yield)
    local chains={}
    local claims={}
    local passIndex={}
    for _,r in ipairs(rv and rv.results or {}) do
        if r.verdict=="PASS" and r.type=="remote" then passIndex[#passIndex+1]=r end
    end
    local specRules={}
    local doc=specDoc()
    if doc and type(doc.rules)=="table" then for _,rule in ipairs(doc.rules) do if type(rule)=="table" and rule.id then specRules[tostring(rule.id)]=rule end end end
    local passByName={}
    for _,r in ipairs(passIndex) do
        local rule=specRules[r.id]
        if rule and rule.remote then
            local nm=lastSeg(rule.remote)
            passByName[nm]=passByName[nm] or {}
            passByName[nm][#passByName[nm]+1]=r.id
        end
    end
    local function verifiedBy(raw)
        local ids={}
        if not raw.observed then return ids end
        for _,cand in ipairs({passByName[lastSeg(raw.remote)] or {},passByName[tostring(raw.remoteId)] or {}}) do
            for _,id in ipairs(cand) do
                local rule=specRules[id]
                if remoteMatches(raw,rule) and checkExpect(raw,rule.expect or {},tonumber(rule.tolerance) or 0)==nil then ids[#ids+1]=id end
            end
        end
        return ids
    end
    local hypByRemote={}
    for _,card in ipairs(mechanics and mechanics.mechanics or {}) do
        hypByRemote[card.remote]={failureConditions=card.failureConditions,cooldown=card.cooldown,pattern=card.pattern}
    end
    local ledger={FACT=0,HYPOTHESIS=0,VERIFIED=0}
    for i,raw in ipairs(calls) do
        local grp=tailN(raw.remote,2).."|"..argGroup(raw)
        local cl=claims[grp]
        if not cl then cl={remote=tailN(raw.remote,2),args=argGroup(raw),calls=0,observed=0,outcomes={},effects={},verifiedRules={}};claims[grp]=cl end
        cl.calls=cl.calls+1
        local vids={}
        if raw.observed then
            cl.observed=cl.observed+1
            cl.outcomes[raw.outcome or "?"]=(cl.outcomes[raw.outcome or "?"] or 0)+1
            for _,d in ipairs(numDiffs(raw)) do
                local ef=cl.effects[d.key]
                if not ef then ef={values={},pos=0,neg=0};cl.effects[d.key]=ef end
                if #ef.values<30 then ef.values[#ef.values+1]=d.delta end
                if d.delta>0 then ef.pos=ef.pos+1 elseif d.delta<0 then ef.neg=ef.neg+1 end
            end
            vids=verifiedBy(raw)
            for _,id in ipairs(vids) do cl.verifiedRules[id]=true end
        end
        if #chains<400 then
            local cond={}
            if raw.preState then
                for k in pairs(raw.stateDiff or {}) do if raw.preState[k]~=nil then cond[k]=raw.preState[k] end end
            end
            local hyp=hypByRemote[raw.remote]
            local ch={id=("E%04d"):format(i),t=raw.t,scanId=raw.scanId,remote=tailN(raw.remote,3),method=raw.method,args=tostring(raw.argsText or ""):sub(1,100),
                action=raw.trigger and {class="FACT",kind=raw.trigger.kind,ui=tailN(raw.trigger.path,3),label=raw.trigger.label,ageSeconds=raw.trigger.ageSeconds,link="HYPOTHESIS: UI kich hoat <=1.5s truoc goi"} or {class="NONE",note="khong co thao tac UI ghi nhan truoc goi"},
                condition={class=raw.observed and "FACT" or "NONE",preStateOfChangedKeys=next(cond) and cond or nil,
                    hypotheses=(hyp and hyp.failureConditions and #hyp.failureConditions>0) and {class="HYPOTHESIS",items=hyp.failureConditions} or nil},
                state={class=raw.observed and "FACT" or "NONE",diff=raw.stateDiff},
                result={class=raw.observed and "FACT" or "NONE",outcome=raw.outcome or "not_observed",notices=raw.notices,serverResponses=raw.responses},
                causality={class="HYPOTHESIS",basis="thay doi trong cua so ~2s sau goi",confounded=raw.concurrentCalls and true or nil},
                verification=#vids>0 and {class="VERIFIED",rules=vids} or nil}
            chains[#chains+1]=ch
            if raw.observed then ledger.FACT=ledger.FACT+3 end
            if raw.trigger then ledger.FACT=ledger.FACT+1 end
            ledger.HYPOTHESIS=ledger.HYPOTHESIS+1
            if #vids>0 then ledger.VERIFIED=ledger.VERIFIED+1 end
        end
        if yield and i%2000==0 then yield() end
    end
    -- tong hop menh de + mau thuan
    local claimList,contradictions={}, {}
    for _,cl in pairs(claims) do
        local effects={}
        for k,ef in pairs(cl.effects) do
            local mn,mx=math.huge,-math.huge
            for _,v in ipairs(ef.values) do if v<mn then mn=v end;if v>mx then mx=v end end
            local consistent=(#ef.values>=3 and mn==mx)
            effects[#effects+1]={key=k,samples=#ef.values,min=r3(mn),max=r3(mx),constantDelta=consistent and r3(mn) or nil}
            if ef.pos>0 and ef.neg>0 then
                contradictions[#contradictions+1]={kind="effect_sign_varies",remote=cl.remote,args=cl.args,key=k,increases=ef.pos,decreases=ef.neg,
                    explanation="Cung Remote+tham so lam khoa vua tang vua giam: co the do nguon khac thay doi dong thoi, hoac phu thuoc dieu kien an."}
            end
        end
        table.sort(effects,function(a,b) return a.key<b.key end)
        local sc,nc,fm=cl.outcomes.state_changed or 0,cl.outcomes.no_change or 0,cl.outcomes.failure_message or 0
        if sc>0 and (nc+fm)>0 then
            contradictions[#contradictions+1]={kind="inconsistent_outcome",remote=cl.remote,args=cl.args,stateChanged=sc,noChange=nc,failureMessage=fm,
                explanation="Cung hanh dong luc thanh cong luc khong: co dieu kien an (tai nguyen/cooldown/trang thai). Xem failureConditions trong MECHANICS."}
        end
        local vr=sortedKeys(cl.verifiedRules)
        local cls
        if #vr>0 then cls="VERIFIED"
        elseif cl.observed>=3 and (sc==cl.observed or (nc+fm)==cl.observed) then cls="HYPOTHESIS_STRONG"
        elseif cl.observed>0 then cls="HYPOTHESIS"
        else cls="FACT_CALL_ONLY" end
        claimList[#claimList+1]={claim=("%s %s"):format(cl.remote,cl.args),remote=cl.remote,args=cl.args,class=cls,calls=cl.calls,observed=cl.observed,outcomes=cl.outcomes,effects=effects,verifiedByRules=#vr>0 and vr or nil}
    end
    local order={VERIFIED=1,HYPOTHESIS_STRONG=2,HYPOTHESIS=3,FACT_CALL_ONLY=4}
    table.sort(claimList,function(a,b)
        if order[a.class]~=order[b.class] then return order[a.class]<order[b.class] end
        if a.observed~=b.observed then return a.observed>b.observed end
        return a.claim<b.claim
    end)
    for _,r in ipairs(rv and rv.results or {}) do
        if r.verdict=="FAIL" then contradictions[#contradictions+1]={kind="spec_violation",rule=r.id,source=r.source,failures=r.failures or r.violations,reasons=r.reasons,
            explanation="Du lieu quan sat trai voi dac ta cua nha phat trien."} end
    end
    -- thay doi state khong gan voi goi Remote nao
    local idx=makeCallIndex(calls)
    local unattributed={}
    local uaN=0
    for _,e in ipairs(ST.log) do
        if not e.noisy and e.k:sub(1,3)~="UI." and not idx.before(e.c,CAUSE_WINDOW) then
            uaN=uaN+1
            local u=unattributed[e.k]
            if not u then u={key=e.k,changes=0,withUiAction=0};unattributed[e.k]=u end
            u.changes=u.changes+1
            if e.ui then u.withUiAction=u.withUiAction+1 end
        end
    end
    local uaList={}
    for _,u in pairs(unattributed) do uaList[#uaList+1]=u end
    table.sort(uaList,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
    return {schema="RUM_EVIDENCE_V1",ledger=ledger,claims=capList(claimList,120),contradictions=capList(contradictions,80),chains=chains,
        unattributedStateChanges={total=uaN,byKey=capList(uaList,30),note="FACT: gia tri doi; nguyen nhan chua ro (thu nhap tu dong, server day xuong, timer...)."},
        legend={FACT="quan sat truc tiep (goi xay ra, gia tri truoc/sau, thong bao)",HYPOTHESIS="suy luan tu tuong quan thoi gian/mau lap",HYPOTHESIS_STRONG=">=3 mau dong nhat, chua co dac ta",VERIFIED="khop rule trong spec cua nha phat trien va rule do PASS"},
        note="Moi chuoi: hanh dong -> dieu kien -> trang thai -> ket qua. Lien ket nhan qua LUON la HYPOTHESIS tru khi co rule spec PASS."}
end

-- ======================= 11. MASTER DATABASE V2 =======================
local function hashStr(s)
    local h=5381
    for i=1,#s do h=(h*33+s:byte(i))%4294967296 end
    return ("%08x"):format(h)
end
local function dbStats(db)
    local present=0
    for _,k in ipairs(db.order) do if db.objects[k].present then present=present+1 end end
    local pt=db.playtest
    local extraN=0
    if db.extra then for _,n in pairs(db.extra.n or {}) do extraN=extraN+n end end
    return {objects=#db.order,objectsPresent=present,remotes=count(db.remotes),links=count(db.links),scripts=count(db.scripts),seriesKeys=count(db.series),
        rawCalls=#db.rawCalls,rawIncoming=#db.rawIncoming,playtestSegments=pt and #pt.segments or 0,playtestEvents=pt and pt.totalEvents or 0,extraEntries=extraN,scans=#db.scans}
end
function M.dbConsistency(db)
    local issues={}
    local function add(code,sev,detail,fix) issues[#issues+1]={code=code,severity=sev,detail=detail,fix=fix} end
    if db.counters.objectsNew~=#db.order then add("object_counter_mismatch","error",{objectsNew=db.counters.objectsNew,order=#db.order},"Bao loi: khoa doi tuong") end
    local keyN=count(db.rawKeys)
    if keyN~=#db.rawCalls+#db.rawIncoming+(db.v2 and db.v2.contentDuplicatesRemoved or 0) then
        add("raw_key_mismatch","info",{rawKeys=keyN,rawCalls=#db.rawCalls,rawIncoming=#db.rawIncoming},"Khac biet do loai trung noi dung hoac tran; khong mat du lieu da luu")
    end
    local orphan=0
    for _,x in ipairs(db.rawCalls) do if x.remoteId and not db.remotes[x.remoteId] then orphan=orphan+1 end end
    if orphan>0 then add("raw_calls_without_remote_summary","info",{count=orphan},"Goi tho gop tu REC truoc lan quet ke tiep; se co tong hop sau lan quet sau") end
    local pt=db.playtest
    if pt then
        local s=0
        local seenSeg={}
        for _,sg in ipairs(pt.segments) do
            s=s+(sg.count or 0)
            local fp=tostring(sg.startedAtUnix).."|"..tostring(sg.count).."|"..tostring(sg.elapsedSeconds)
            if seenSeg[fp] then add("duplicate_playtest_segment","warn",{segment=sg.segment},"Segment trung noi dung") end
            seenSeg[fp]=true
        end
        if s~=pt.totalEvents then add("playtest_total_mismatch","error",{sum=s,total=pt.totalEvents},"Bao loi") end
    end
    local last=db.scans[#db.scans]
    if last then
        local present=0
        for _,k in ipairs(db.order) do if db.objects[k].present then present=present+1 end end
        if present~=last.objects.total then add("present_vs_last_scan","warn",{present=present,lastScanRecords=last.objects.total},"Kiem tra khoa path|class#n") end
        for k,sr in pairs(db.series) do
            for _,sgm in ipairs(sr.segments or {}) do
                if (sgm.scan or 0)>(last.sequence or 0) then add("series_future_scan","error",{key=k,scan=sgm.scan},"Bao loi");break end
            end
        end
    end
    if db.v2 then
        local prevV=0
        for _,h in ipairs(db.v2.history) do
            if h.version<=prevV then add("version_not_monotonic","error",{version=h.version},"Bao loi");break end
            prevV=h.version
        end
    end
    return issues
end
function M.dbAfterMerge(db,rep,snap,reason)
    db.v2=db.v2 or {schema="RUM_MASTER_DB_V2",version=0,history={},contentDuplicatesRemoved=0,lastHash=nil}
    local v2=db.v2
    -- chong trung theo NOI DUNG (cung Remote + clock + tham so) ngoai khoa scanId:index
    local seen,keep,removed={}, {}, 0
    for _,x in ipairs(db.rawCalls) do
        if type(x.clock)=="number" then
            local k=tostring(x.remote).."|"..tostring(x.method).."|"..tostring(x.clock).."|"..tostring(x.argsText)
            if seen[k] then removed=removed+1 else seen[k]=true;keep[#keep+1]=x end
        else keep[#keep+1]=x end
    end
    if removed>0 then db.rawCalls=keep;v2.contentDuplicatesRemoved=v2.contentDuplicatesRemoved+removed end
    local st=dbStats(db)
    local parts={}
    for _,k in ipairs(sortedKeys(st)) do parts[#parts+1]=k.."="..tostring(st[k]) end
    local h=hashStr(table.concat(parts,";"))
    local prev=v2.history[#v2.history]
    local delta={}
    if prev then for k,v in pairs(st) do if type(v)=="number" and type(prev.stats[k])=="number" and v~=prev.stats[k] then delta[k]=v-prev.stats[k] end end end
    v2.version=v2.version+1
    local entry={version=v2.version,utc=utc(),reason=reason or "scan_merge",scanId=rep and rep.scanId or nil,sequence=rep and rep.sequence or nil,stats=st,delta=delta,hash=h,
        contentChanged=(v2.lastHash~=h),contentDuplicatesRemovedThisMerge=removed}
    v2.history[#v2.history+1]=entry
    if #v2.history>100 then table.remove(v2.history,1) end
    v2.lastHash=h
    v2.issues=M.dbConsistency(db)
    v2.checkedAtUtc=utc()
    pcall(M.writeSessionIndex,db)
    return entry
end
function M.writeSessionIndex(db)
    if type(writefile)~="function" then return end
    local fname="RUM_MASTER_"..tostring(game.PlaceId).."_INDEX.json"
    local idx={schema="RUM_MASTER_INDEX_V1",placeId=game.PlaceId,sessions={}}
    local prev=RUM.Storage.readJson(fname,2*1024*1024)
    if prev and type(prev.sessions)=="table" then idx.sessions=prev.sessions end
    local found=nil
    for _,s in ipairs(idx.sessions) do if s.sessionId==V7.sessionId then found=s end end
    if not found then found={sessionId=V7.sessionId,createdAtUtc=db.createdAtUtc};idx.sessions[#idx.sessions+1]=found end
    local last=db.v2.history[#db.v2.history]
    found.updatedAtUtc=utc();found.version=db.v2.version;found.hash=last and last.hash;found.stats=last and last.stats
    found.filesPrefix=("RUM_MASTER_%s_%s"):format(tostring(game.PlaceId),tostring(V7.sessionId))
    while #idx.sessions>50 do table.remove(idx.sessions,1) end
    idx.updatedAtUtc=utc()
    idx.note="Chi muc lich su cac phien Master cua PlaceId nay (khong chua du lieu chi tiet). Moi phien co bo file rieng theo filesPrefix."
    local ok,data=pcall(function() return HttpService:JSONEncode(idx) end)
    if ok then RUM.Storage.write(fname,data) end
    M.lastIndexFile=fname
end
function M.dbHistoryExport(db)
    local v2=db.v2 or {}
    return {schema="RUM_MASTER_DB_V2_HISTORY",version=v2.version,history=v2.history,consistencyIssues=v2.issues or M.dbConsistency(db),
        contentDuplicatesRemoved=v2.contentDuplicatesRemoved,sessionIndexFile=M.lastIndexFile,counters=db.counters,
        note="Moi lan hop nhat (quet / dung REC) tang version. hash = dau van tay tong so; contentChanged=false nghia la lan hop nhat khong them gi moi."}
end

-- ======================= TONG HOP (chay sau moi lan quet / theo yeu cau) =======================
M.last=nil
function M.analyzeAll(db,snap,yield,force)
    local t0=os.clock()
    local okM0,mem0=pcall(collectgarbage,"count")
    if not okM0 or type(mem0)~="number" then mem0=nil end
    if M.spec.status=="not_loaded" then pcall(M.loadSpec) end
    -- dung chung ket qua: neu Master/Playtest/state/spec khong doi thi tra ket qua cu, khong xu ly lai (force=true de bat buoc)
    local nRaw=#(db and db.rawCalls or {})+#(V7.comm.rawCalls or {})
    local key=table.concat({db and db.v2 and tostring(db.v2.version) or "nodb",tostring(nRaw),tostring(ST.seq),tostring(#ST.log),tostring(M.spec.status),
        tostring(snap and snap.sequence or 0),tostring(#PT.sessions),tostring(PT.current~=nil),tostring(RUM.Intel and RUM.Intel.diskLast and RUM.Intel.diskLast.stats.diskOnly or 0)},"|")
    if not force and M.last and M._analysisKey==key then
        M.cacheHits=(M.cacheHits or 0)+1
        if db then db.v9=M.last end
        if snap then snap.v9=M.last end
        return M.last
    end
    diffCache=setmetatable({},{__mode="k"})
    local calls=allCalls(db)
    local diskLast=RUM.Intel and RUM.Intel.diskLast
    if diskLast and #diskLast.calls>0 then
        for _,x in ipairs(diskLast.calls) do calls[#calls+1]=x end
        table.sort(calls,function(a,b)
            local ca,cb=a.clock or 0,b.clock or 0
            if ca~=cb then return ca<cb end
            return (a.callIndex or 0)<(b.callIndex or 0)
        end)
    end
    local out={schema="RUM_V9_SYSTEMS_V1",version=M.VERSION,builtAtUtc=utc(),sessionId=V7.sessionId,spec={status=M.spec.status,filename=M.spec.filename,counts=M.spec.counts},
        basis={callsConsidered=#calls,validCalls=0,stateKeys=count(ST.keys),stateLogEntries=#ST.log,stateLogTrimmed=ST.dropped,keyframes=#ST.keyframes,scansMerged=db and #db.scans or 0}}
    for _,c in ipairs(calls) do if validCall(c) then out.basis.validCalls=out.basis.validCalls+1 end end
    local function step(name,fn)
        local ok,res=pcall(fn)
        if not ok then res={status="error",error=tostring(res):sub(1,200)};log("ERROR","V9 "..name..": "..tostring(res.error)) end
        if yield then yield() end
        return res
    end
    local mechanics=snap and snap.mechanics
    out.stateMachines=step("state machine",function() return M.buildStateMachines(calls,yield) end)
    out.economy=step("economy",function() return M.buildEconomy(calls,yield) end)
    out.progression=step("progression",function() return M.buildProgression(calls,out.economy,yield) end)
    out.loops=step("loops",function() return M.buildLoops(calls,out.economy,out.progression,yield) end)
    out.dependencyGraph=step("dependency graph",function() return M.buildDependencyGraph(calls,out.economy,out.progression,out.loops,snap) end)
    out.ruleValidation=step("rule validation",function() return M.validateRules(calls,out.stateMachines,out.progression,out.economy) end)
    out.evidence=step("evidence",function() return M.buildEvidence(calls,out.ruleValidation,mechanics,yield) end)
    out.dataFilter=step("smart filter",function() return M.buildFilter(snap,db,yield) end)
    out.playtest={current=M.ptStatus(),sessions=PT.sessions}
    out.masterDbV2=db and db.v2 and {version=db.v2.version,issues=db.v2.issues,contentDuplicatesRemoved=db.v2.contentDuplicatesRemoved,lastHistory=db.v2.history[#db.v2.history]} or nil
    out.performance=step("profiler",function() return M.profileReport(db) end)
    out.deep=step("deep",function()
        local okPv,pv=pcall(function() return game.PlaceVersion end)
        local d=RUM.Deep.analyze({db=db,calls=calls,ST=ST,sessionId=V7.sessionId,placeVersion=okPv and pv or nil})
        RUM.Metrics.rumRecords=RUM.Metrics.rumRecords+#calls
        pcall(RUM.State.request,false)
        return d
    end)
    -- bao cao thong nhat theo co che: chi doc ket qua da co (7 lop/V8M + 12 he thong + phan tich sau), khong quet lai
    out.unified=step("unified",function()
        local okPv2,pv2=pcall(function() return game.PlaceVersion end)
        local mItems=(db and db.analysis and db.analysis.mechanisms and db.analysis.mechanisms.items) or (snap and snap.mechanismAnalysis and snap.mechanismAnalysis.items) or {}
        -- 7 nang luc bo sung (thich nghi / bat thuong / logic) dung chung calls + ST + ket qua rule da co: khong thu thap hay quet lai
        local doc=specDoc()
        local intel={}
        do
            local genre=(db and db.analysis and db.analysis.genre) or (snap and snap.genre)
            local invNames={}
            for _,e in pairs(db and db.remotes or {}) do if type(e)=="table" and e.inventory and e.path then invNames[lastSeg(e.path)]=true end end
            local okP,plan=pcall(RUM.Intel.plan,genre,{hasSpec=doc~=nil,validCalls=out.basis.validCalls,stateChanges=#ST.log,mechanisms=#mItems})
            intel.plan=okP and plan or nil
            local okA,an=pcall(RUM.Intel.anomalies,calls,ST,intel.plan)
            intel.anomalies=okA and an or {}
            local specRules={}
            if doc and type(doc.rules)=="table" then for _,rule in ipairs(doc.rules) do if type(rule)=="table" and rule.id then specRules[tostring(rule.id)]=rule end end end
            local withRule={}
            for _,r in ipairs(out.ruleValidation and out.ruleValidation.results or {}) do
                local c={}
                for k,v in pairs(r) do c[k]=v end
                c.rule=specRules[tostring(r.id)]
                withRule[#withRule+1]=c
            end
            local okL,lg=pcall(RUM.Intel.logic,withRule,doc,invNames,ST)
            intel.logic=okL and lg or nil
            -- Runtime / Integrity / Property / Change: chi doc calls + db.objects da co
            local okRt,rt=pcall(RUM.Intel.runtime,calls,4.0)
            intel.runtime=okRt and rt or nil
            local okIg,ig=pcall(RUM.Intel.integrity,calls,4.0)
            intel.integrity=okIg and ig or nil
            local okPr,pr=pcall(RUM.Intel.properties,db and db.objects)
            intel.properties=okPr and pr or nil
            local okDq,dq=pcall(RUM.Intel.dataQuality,intel.integrity,intel.runtime,intel.properties)
            intel.dataQuality=okDq and dq or nil
            -- quan sat giao tiep runtime: giao tiep, dong thoi gian, tuong quan, loi, cay doi tuong, thay doi giua phien
            local function safe(f,...)
                local ok,v=pcall(f,...)
                return ok and v or nil
            end
            intel.comm=safe(RUM.Intel.comm,calls)
            intel.timeline=safe(RUM.Intel.timeline,calls)
            intel.correlate=safe(RUM.Intel.correlate,calls)
            intel.errors=safe(RUM.Intel.errors,calls)
            intel.explorer=safe(RUM.Intel.explorer,db and db.objects)
            if intel.explorer then intel.explorer.tree=safe(RUM.Intel.treeText,db and db.objects,3,40) end
            intel.references=safe(RUM.Intel.references,db and db.objects,snap and snap.sourceLayer)
            intel.periodic=safe(RUM.Intel.periodic,ST,calls)
            intel.stateSeries=safe(RUM.Intel.stateSeries,ST)
            intel.remoteDetails=safe(RUM.Intel.remoteDetails,calls,8,10)
            intel.coverage=safe(RUM.Intel.coverage,db,calls,ST,snap,out.deep and out.deep.coverage)
            intel.reliability=safe(RUM.Intel.reliability,calls,ST,{window=4.0})
            intel.remoteInspector=safe(RUM.Intel.remoteInspector,calls,ST,{maxRemotes=10,perRemote=25})
            intel.remoteLog=safe(RUM.Intel.remoteLog,calls,{limit=40})
            do
                local okCr,cr=pcall(function() return V7.captureReport and V7.captureReport() end)
                intel.capture=(okCr and cr) and safe(RUM.Intel.captureCoverage,cr,calls) or nil
                intel.verify=(okCr and cr) and cr.verify or nil
            end
            intel.argSchema=safe(RUM.Intel.argumentSchema,calls,{maxRemotes=8})
            intel.attribution=safe(RUM.Intel.attribution,calls,ST,{window=4.0})
            intel.sequences=safe(RUM.Intel.sequences,calls,nil)
            intel.behavior=safe(RUM.Intel.behavior,calls,ST,nil)
            intel.validation=safe(RUM.Intel.validate,calls,ST,nil)
            pcall(RUM.Intel.annotateRules,intel.behavior,intel.sequences,intel.validation)
            intel.protocol=safe(RUM.Intel.protocol,RUM.Unify.ledger,V7.sessionId,okPv2 and pv2 or nil,calls)
            intel.causal=safe(RUM.Intel.causal,calls,ST,intel.periodic)
            intel.replay=safe(RUM.Replay.check,RUM.Unify.ledger,{calls=calls,ST=ST})
            intel.disk=RUM.Intel.diskLast and RUM.Intel.diskLast.stats or nil
            intel.schemaEvolution=safe(RUM.Intel.schemaEvolution,RUM.Unify.ledger,V7.sessionId,okPv2 and pv2 or nil,calls,nil)
            intel.smart=safe(RUM.Intel.smartCorrelation,intel.attribution,intel.causal,nil,intel.validation,intel.reliability)
            do
                local called={}
                for _,c in ipairs(calls) do called[tostring(c.remote)]=true end
                local unc={}
                for id in pairs(db and db.remotes or {}) do if not called[tostring(id)] then unc[#unc+1]=tostring(id) end end
                table.sort(unc)
                if RUM.V11.enabled then intel.sessionCompare=safe(RUM.Intel.sessionCompare,RUM.Unify.ledger,V7.sessionId,okPv2 and pv2 or nil,calls) end
                intel.advisor=safe(RUM.Intel.advisor,{calls=calls,uncalled=unc,argSchema=intel.argSchema,attribution=intel.attribution,smart=intel.smart,behavior=intel.behavior,sequences=intel.sequences,capture=intel.capture})
            end
            intel.changes=safe(RUM.Intel.changeTrack,RUM.Unify.ledger,V7.sessionId,okPv2 and pv2 or nil,db and db.objects)
            do
                local okM1,mem1=pcall(collectgarbage,"count")
                intel.perf={seconds=r3(os.clock()-t0),memKB=(mem0 and okM1 and type(mem1)=="number") and math.floor(mem1-mem0) or nil,calls=#calls,snapshots=(V7.snapStats and safe(V7.snapStats)) or nil,note="Đo bằng os.clock/collectgarbage trong môi trường hiện tại; memKB có thể âm do GC."}
            end
            -- hoi quy V8M: ket qua tung lan quet so voi Master (khong bo V8M; chi tich luy bang chung de quyet dinh sau)
            local masterItems=db and db.analysis and db.analysis.mechanisms and db.analysis.mechanisms.items
            local scanItems=snap and snap.mechanismAnalysis and snap.mechanismAnalysis.items
            local okR,cmp=pcall(RUM.Intel.compareMechanisms,scanItems,masterItems)
            if okR then
                intel.v8mRegression=cmp
                local okE,ev=pcall(RUM.Intel.v8mEvidence,RUM.Unify.ledger,V7.sessionId,cmp)
                intel.v8mEvidence=okE and ev or nil
            end
        end
        return RUM.Unify.build({
            ledger=RUM.Unify.ledger,sessionId=V7.sessionId,placeVersion=okPv2 and pv2 or nil,intel=intel,spec=doc,
            items=mItems,
            a=out,deep=out.deep,remotes=db and db.remotes,ST=ST,calls=calls})
    end)
    out.analysisSeconds=r3(os.clock()-t0)
    M.last=out
    M._analysisKey=key
    M.analysisRuns=(M.analysisRuns or 0)+1
    if db then db.v9=out end
    if snap then snap.v9=out end
    return out
end

-- ======================= 12. AI REPORT GENERATOR =======================
function M.buildAIReport(db,snap)
    local a=M.last or {}
    local master=db and db.analysis or {}
    local systems={}
    for _,it in ipairs((master.mechanisms and master.mechanisms.items) or (snap and snap.mechanismAnalysis and snap.mechanismAnalysis.items) or {}) do
        if #systems>=20 then break end
        local ev=it.fields and it.fields.Evidence and it.fields.Evidence.value or {}
        systems[#systems+1]={system=it.system,group=it.group,status=it.status,readiness=it.readiness,evidence={records=ev.records,scripts=ev.scripts,observedRemotes=ev.observedRemotes,outcomesChanged=ev.outcomesChanged},
            missing=it.fields and it.fields.MissingData and it.fields.MissingData.value or nil}
    end
    local econ={}
    for _,r in ipairs((a.economy and a.economy.resources) or {}) do
        local fa,si={}, {}
        for _,f in ipairs(r.faucets or {}) do fa[#fa+1]=("%s(+%s x%d)"):format(f.remote,tostring(f.total),f.count) end
        for _,f in ipairs(r.sinks or {}) do si[#si+1]=("%s(%s x%d)"):format(f.remote,tostring(f.total),f.count) end
        local prices={}
        for _,p in ipairs(r.priceCatalog or {}) do if p.value then prices[#prices+1]=("%s %s = %s"):format(p.remote,p.args,tostring(p.value)) end;if #prices>=5 then break end end
        econ[#econ+1]={key=r.key,declared=r.declared,earnPerMin=r.ratesPerMinute and r.ratesPerMinute.earn,spendPerMin=r.ratesPerMinute and r.ratesPerMinute.spend,
            sinkToFaucet=r.sinkToFaucetRatio,faucets=fa,sinks=si,prices=prices,passive=r.passive and {gained=r.passive.gained,lost=r.passive.lost},flags=r.flags}
        if #econ>=12 then break end
    end
    local sms={}
    for _,m in ipairs((a.stateMachines and a.stateMachines.declared) or {}) do
        local tr={}
        for _,t in ipairs(m.transitions or {}) do tr[#tr+1]=("%s->%s [%s x%d]"):format(t.from,t.to,t.status,t.count or 0) end
        sms[#sms+1]={id=m.id,status=m.status,transitions=tr,keysNotCaptured=m.keysNotCaptured}
    end
    for _,m in ipairs((a.stateMachines and a.stateMachines.auto) or {}) do
        if #sms>=14 then break end
        local tr={}
        for i,t in ipairs(m.transitions or {}) do
            if i>5 then break end
            local cz=t.causes and t.causes[1]
            tr[#tr+1]=("%s->%s x%d%s"):format(t.from,t.to,t.count,cz and (" (gan "..cz.remote..")") or "")
        end
        sms[#sms+1]={id="auto:"..m.key,status="auto_detected",transitions=tr}
    end
    local loops={}
    for _,l in ipairs((a.loops and a.loops.detectedLoops) or {}) do
        loops[#loops+1]={steps=table.concat(l.steps," -> "),roles=l.pattern,iterations=l.completedIterations,core=l.isCoreLoopCandidate}
        if #loops>=6 then break end
    end
    for _,l in ipairs((a.loops and a.loops.declaredLoops) or {}) do loops[#loops+1]={declared=l.id,status=l.status,iterations=l.completedIterations} end
    local prog={}
    for _,t in ipairs((a.progression and a.progression.tracks) or {}) do
        prog[#prog+1]={key=t.key,role=t.role,increases=t.increases,current=t.current,medianSecondsBetweenIncreases=t.medianSecondsBetweenIncreases,sources=t.sources,xpPerLevelObserved=t.xpPerLevelObserved}
    end
    local rv=a.ruleValidation or {}
    local ruleLines={}
    for _,r in ipairs(rv.results or {}) do
        if r.verdict~="PASS" or #ruleLines<20 then
            ruleLines[#ruleLines+1]={id=r.id,type=r.type,verdict=r.verdict,samples=r.samples,reasons=r.reasons,blockedBy=r.blockedBy,firstFailure=r.failures and r.failures[1] or (r.violations and r.violations[1]) or nil}
        end
        if #ruleLines>=40 then break end
    end
    local ev=a.evidence or {}
    local claims={}
    for _,c in ipairs(ev.claims or {}) do
        if #claims>=25 then break end
        local eff={}
        for _,e in ipairs(c.effects or {}) do eff[#eff+1]=e.constantDelta and (e.key.."="..tostring(e.constantDelta)) or (e.key.."["..tostring(e.min)..".."..tostring(e.max).."]") end
        claims[#claims+1]={claim=c.claim,class=c.class,observed=c.observed,outcomes=c.outcomes,effects=table.concat(eff,", ")}
    end
    local chains={}
    for i=math.max(1,#(ev.chains or {})-14),#(ev.chains or {}) do
        local ch=ev.chains[i]
        chains[#chains+1]={remote=ch.remote,args=ch.args,ui=ch.action and ch.action.ui,outcome=ch.result and ch.result.outcome,diff=ch.state and ch.state.diff,verified=ch.verification and ch.verification.rules}
    end
    local missing={}
    for _,m in ipairs((master.missing and master.missing.items) or (snap and snap.missingData and snap.missingData.items) or {}) do missing[#missing+1]=m.code..": "..tostring(m.detail) end
    local questions={}
    for _,q in ipairs((master.missing and master.missing.requestFromOwner) or {}) do questions[#questions+1]=q end
    if M.spec.status~="ok" then
        missing[#missing+1]="spec_missing: chua co RUM_Spec_"..tostring(game.PlaceId)..".json; khong co ket qua VERIFIED/FAIL theo dac ta"
        questions[#questions+1]="Cung cap dac ta RUM_SPEC_V1: he thong, tai nguyen, may trang thai, phu thuoc, vong lap, rule (xem RUM_Spec_example.json)"
    end
    for _,m in ipairs((a.stateMachines and a.stateMachines.declared) or {}) do
        if m.keysNotCaptured then missing[#missing+1]=("state_keys_not_captured(%s): %s"):format(m.id,table.concat(m.keysNotCaptured,",")) end
        for _,t in ipairs(m.transitions or {}) do
            if t.status=="UNDECLARED" then questions[#questions+1]=("May trang thai %s: buoc chuyen %s->%s quan sat duoc nhung khong khai bao - day la loi hay spec thieu?"):format(m.id,t.from,t.to) end
        end
    end
    for _,r in ipairs(rv.results or {}) do
        if r.verdict=="BLOCKED" then missing[#missing+1]=("rule_blocked(%s): %s"):format(r.id,table.concat(r.blockedBy or {},",")) end
        if r.verdict=="NO DATA" then missing[#missing+1]=("rule_no_data(%s): can choi hanh dong tuong ung"):format(r.id) end
    end
    for _,c in ipairs(ev.contradictions or {}) do
        if c.kind=="inconsistent_outcome" and #questions<40 then questions[#questions+1]=("Dieu kien thanh cong cua %s %s la gi? (%d thanh cong / %d khong doi / %d bao loi)"):format(c.remote,c.args,c.stateChanged or 0,c.noChange or 0,c.failureMessage or 0) end
    end
    local perf=a.performance or {}
    return {schema="RUM_AI_REPORT_V1",generatedAtUtc=utc(),
        readingGuide={purpose="Bao cao toi uu cho AI: tom tat he thong, bang chung, co che, mau thuan, thong tin con thieu.",
            labels={FACT="quan sat truc tiep",HYPOTHESIS="suy luan tu tuong quan, chua xac minh",HYPOTHESIS_STRONG=">=3 mau dong nhat",VERIFIED="khop dac ta nha phat trien va PASS"},
            verdicts=rv.legend,
            rules={"Khong coi HYPOTHESIS la su that.","Client khong doc duoc logic server.","Ten Remote/khoa chi la goi y ve chuc nang.","Tuong quan thoi gian khong phai nhan qua."}},
        game={placeId=game.PlaceId,gameId=game.GameId,sessionId=V7.sessionId,scansMerged=db and #db.scans or 0,masterVersion=db and db.v2 and db.v2.version or nil,
            genre=master.genre and {result=master.genre.result,top=master.genre.top} or nil,specStatus=M.spec.status},
        dataBasis=a.basis,
        systemsSummary=systems,
        stateMachines=sms,
        dependencyChains=a.dependencyGraph and a.dependencyGraph.chains or {},
        dependencyEdges=(function() local o={};for i,e in ipairs((a.dependencyGraph and a.dependencyGraph.edgeList) or {}) do if i>30 then break end;o[#o+1]=("%s -[%s%s]-> %s (%s x%d)"):format(e.from,e.type,e.label and (":"..e.label) or "",e.to,e.status,e.count) end;return o end)(),
        economy=econ,conversions=a.economy and capList((function() local o={};for i,c in ipairs(a.economy.conversions or {}) do o[i]=c end;return o end)(),8) or {},
        progression=prog,unlocks=a.progression and capList((function() local o={};for i,u in ipairs(a.progression.unlocks or {}) do o[i]=u end;return o end)(),20) or {},
        loops=loops,
        ruleValidation={summary=rv.summary,items=ruleLines},
        evidence={ledger=ev.ledger,topClaims=claims,recentChains=chains,unattributed=ev.unattributedStateChanges and ev.unattributedStateChanges.byKey and capList((function() local o={};for i,x in ipairs(ev.unattributedStateChanges.byKey) do o[i]=x end;return o end)(),10) or nil},
        contradictions=capList((function() local o={};for i,c in ipairs(ev.contradictions or {}) do o[i]={kind=c.kind,remote=c.remote,rule=c.rule,args=c.args,key=c.key,explanation=c.explanation} end;return o end)(),25),
        missingInformation=capList(missing,40),
        questionsForDeveloper=capList(questions,30),
        dataQuality={filter=a.dataFilter and {buckets=(function() local o={};for _,b in ipairs(a.dataFilter.buckets or {}) do o[#o+1]=b.bucket..":"..b.records end;return o end)(),eventLowValueShare=a.dataFilter.events and a.dataFilter.events.lowValueShare} or nil,
            missedEvents=perf.missedEvents,masterIssues=db and db.v2 and db.v2.issues or nil}}
end
local function mdList(lines,items,fmt)
    for _,x in ipairs(items or {}) do lines[#lines+1]="- "..(fmt and fmt(x) or tostring(x)) end
    if not items or #items==0 then lines[#lines+1]="- (khong co)" end
end
local function j(v)
    local ok,s=pcall(function() return HttpService:JSONEncode(v) end)
    return ok and s or tostring(v)
end
function M.renderAIMarkdown(r)
    local L={}
    L[#L+1]="# RUM AI REPORT (schema RUM_AI_REPORT_V1)"
    L[#L+1]=("PlaceId %s | GameId %s | session %s | %d lan quet | Master v%s | spec: %s | %s"):format(tostring(r.game.placeId),tostring(r.game.gameId),tostring(r.game.sessionId),r.game.scansMerged or 0,tostring(r.game.masterVersion),tostring(r.game.specStatus),r.generatedAtUtc)
    L[#L+1]=""
    L[#L+1]="## Cach doc"
    L[#L+1]="Nhan: FACT = quan sat truc tiep; HYPOTHESIS = suy luan; VERIFIED = khop dac ta + PASS. Client khong doc duoc logic server; tuong quan thoi gian khong phai nhan qua."
    L[#L+1]=""
    L[#L+1]="## Co so du lieu"
    L[#L+1]=j(r.dataBasis or {})
    if r.game.genre then L[#L+1]="The loai goi y (chua hieu chuan): "..tostring(r.game.genre.result) end
    L[#L+1]=""
    L[#L+1]="## He thong"
    mdList(L,r.systemsSummary,function(s) return ("%s [%s] status=%s grade=%s remotes_obs=%s doi_state=%s"):format(s.system,s.group,s.status,s.readiness,tostring(s.evidence.observedRemotes),tostring(s.evidence.outcomesChanged)) end)
    L[#L+1]=""
    L[#L+1]="## May trang thai"
    mdList(L,r.stateMachines,function(m) return ("%s (%s): %s"):format(m.id,m.status,table.concat(m.transitions or {},"; ")) end)
    L[#L+1]=""
    L[#L+1]="## Phu thuoc"
    mdList(L,r.dependencyChains)
    mdList(L,r.dependencyEdges)
    L[#L+1]=""
    L[#L+1]="## Kinh te"
    mdList(L,r.economy,function(e) return ("%s: kiem %s/ph, tieu %s/ph, sink/faucet=%s | nguon: %s | tieu: %s | gia: %s | co: %s"):format(e.key,tostring(e.earnPerMin),tostring(e.spendPerMin),tostring(e.sinkToFaucet),table.concat(e.faucets,", "),table.concat(e.sinks,", "),table.concat(e.prices,"; "),table.concat(e.flags or {},",")) end)
    mdList(L,r.conversions,function(c) return ("Quy doi %s: %s -> %s ti le %s (%d mau)"):format(c.remote,c.pay,c.get,tostring(c.medianRate),c.samples) end)
    L[#L+1]=""
    L[#L+1]="## Tien trinh"
    mdList(L,r.progression,function(p) return ("%s (%s): tang %d lan, hien %s, trung vi %ss/lan; nguon %s"):format(p.key,p.role,p.increases or 0,tostring(p.current),tostring(p.medianSecondsBetweenIncreases),j(p.sources or {})) end)
    mdList(L,r.unlocks,function(u) return ("t=%ss %s: %s (%s)"):format(tostring(u.t),u.kind,tostring(u.item),tostring(u.evidence)) end)
    L[#L+1]=""
    L[#L+1]="## Vong lap gameplay"
    mdList(L,r.loops,function(l) if l.declared then return ("Khai bao %s: %s (%d vong)"):format(l.declared,l.status,l.iterations or 0) end return ("%s | %s | %d vong%s"):format(l.steps,l.roles,l.iterations or 0,l.core and " | CORE?" or "") end)
    L[#L+1]=""
    L[#L+1]="## Kiem chung quy tac"
    L[#L+1]=j(r.ruleValidation.summary or {})
    mdList(L,r.ruleValidation.items,function(x) return ("%s [%s] %s mau=%s %s%s"):format(x.id,tostring(x.type),x.verdict,tostring(x.samples),x.reasons and table.concat(x.reasons,",") or "",x.blockedBy and (" blocked_by="..table.concat(x.blockedBy,",")) or "") end)
    L[#L+1]=""
    L[#L+1]="## Bang chung (menh de)"
    L[#L+1]="So cai: "..j(r.evidence.ledger or {})
    mdList(L,r.evidence.topClaims,function(c) return ("[%s] %s | quan sat %d | ket qua %s | hieu ung %s"):format(c.class,c.claim,c.observed,j(c.outcomes),c.effects) end)
    L[#L+1]=""
    L[#L+1]="## Mau thuan"
    mdList(L,r.contradictions,function(c) return ("%s: %s %s %s - %s"):format(c.kind,tostring(c.remote or c.rule),tostring(c.args or ""),tostring(c.key or ""),tostring(c.explanation)) end)
    L[#L+1]=""
    L[#L+1]="## Thong tin con thieu"
    mdList(L,r.missingInformation)
    L[#L+1]=""
    L[#L+1]="## Cau hoi cho nha phat trien"
    mdList(L,r.questionsForDeveloper)
    L[#L+1]=""
    L[#L+1]="## Chat luong du lieu"
    L[#L+1]=j(r.dataQuality or {})
    L[#L+1]=""
    L[#L+1]="END OF AI REPORT"
    return table.concat(L,"\n").."\n"
end
function M.writeAIReport(db,snap)
    if type(writefile)~="function" then return false,"writefile_unavailable" end
    local r=M.buildAIReport(db,snap)
    local base=("RUM_AI_REPORT_%s_%s"):format(tostring(game.PlaceId),tostring(V7.sessionId))
    local md=M.renderAIMarkdown(r)
    local okJ,js=pcall(function() return HttpService:JSONEncode(r) end)
    local ok1=RUM.Storage.write(base..".md",md)
    local ok2=okJ and RUM.Storage.write(base..".json",js)
    M.profReport("ai_report",#md+(okJ and #js or 0),2)
    if not ok1 then return false,"write_error" end
    return true,base..".md",#md,ok2 and base..".json" or nil
end

-- ======================= TOM TAT CHO UI =======================
function M.summaryCards(db)
    local a=M.last
    local cards={}
    local function card(n,title,lines,pct) cards[#cards+1]={n=n,title=title,lines=lines,pct=pct} end
    local spec=M.spec
    if not a then
        card(0,"Chưa phân tích",{{"Bấm PHÂN TÍCH hoặc SCAN. Spec: "..tostring(spec.status),"muted"}})
        return cards
    end
    local sm=a.stateMachines or {}
    do
        local l={}
        for _,m in ipairs(sm.declared or {}) do l[#l+1]={("%s: %s · %d chuyển chưa khai báo"):format(m.id,m.status,m.undeclaredTransitions or 0),m.status=="consistent_with_spec" and "ok" or "warn"} end
        l[#l+1]={("Tự phát hiện %d máy trạng thái · %d khóa state theo dõi"):format(#(sm.auto or {}),sm.trackedKeys or 0),"text"}
        for i,m in ipairs(sm.auto or {}) do if i>3 then break end;l[#l+1]={("  %s: %s"):format(m.key,table.concat(m.states," | "):sub(1,90)),"muted"} end
        card(1,"Gameplay State Machine",l)
    end
    do
        local dg=a.dependencyGraph or {}
        local l={{("%d node · %d cạnh · %d phụ thuộc khai báo"):format(#(dg.nodes or {}),#(dg.edgeList or {}),dg.declaredDependencies or 0),"text"}}
        for i,c in ipairs(dg.chains or {}) do if i>3 then break end;l[#l+1]={"  "..c,"muted"} end
        card(2,"Gameplay Dependency Graph",l)
    end
    do
        local ev=a.evidence or {}
        local ld=ev.ledger or {}
        local nV,nH=0,0
        for _,c in ipairs(ev.claims or {}) do if c.class=="VERIFIED" then nV=nV+1 elseif c.class:find("HYPOTHESIS") then nH=nH+1 end end
        card(3,"Evidence Correlation Engine",{{("FACT %d · HYPOTHESIS %d · VERIFIED %d"):format(ld.FACT or 0,ld.HYPOTHESIS or 0,ld.VERIFIED or 0),"text"},
            {("%d mệnh đề (%d đã kiểm chứng, %d giả thuyết) · %d mâu thuẫn"):format(#(ev.claims or {}),nV,nH,#(ev.contradictions or {})),(#(ev.contradictions or {})>0) and "warn" or "ok"},
            {("%d thay đổi state không gắn Remote"):format(ev.unattributedStateChanges and ev.unattributedStateChanges.total or 0),"muted"}})
    end
    do
        local st=M.ptStatus()
        local l={}
        if st then l[#l+1]={("ĐANG GHI \"%s\" · %s · %d mốc · %d pha"):format(st.name,st.phase,st.markers,st.phases),"warn"} else l[#l+1]={"Không ghi. Bấm ● REC để bắt đầu phiên.","muted"} end
        for i=#PT.sessions,math.max(1,#PT.sessions-2),-1 do
            local s=PT.sessions[i]
            l[#l+1]={("%s: %d sự kiện · bỏ sót %d (%.1f%%) · %d mốc · %d pha"):format(s.sessionName,s.events,s.missedEvents.total,(s.missedEvents.dropRate or 0)*100,#s.markers,#s.phases),s.missedEvents.total>0 and "warn" or "text"}
        end
        card(4,"Advanced Playtest Recorder",l)
    end
    do
        local l={}
        for i,r in ipairs((a.economy and a.economy.resources) or {}) do
            if i>4 then break end
            l[#l+1]={("%s: +%s/ph −%s/ph · sink/faucet %s %s"):format(r.key,tostring(r.ratesPerMinute.earn),tostring(r.ratesPerMinute.spend),tostring(r.sinkToFaucetRatio or "-"),table.concat(r.flags or {},",")),#(r.flags or {})>0 and "warn" or "text"}
        end
        if #l==0 then l[1]={"Chưa thấy tài nguyên số thay đổi.","muted"} end
        card(5,"Gameplay Economy Analyzer",l)
    end
    do
        local p=a.progression or {}
        local l={{("Level %d khóa · XP %d · Quest %d · %d mở khóa · %d mốc spec"):format(#(p.levelKeys or {}),#(p.xpKeys or {}),#(p.questKeys or {}),#(p.unlocks or {}),#(p.milestones or {})),"text"}}
        for i,t in ipairs(p.tracks or {}) do if i>3 then break end;l[#l+1]={("  %s: tăng %d lần, hiện %s"):format(t.key,t.increases or 0,tostring(t.current)),"muted"} end
        card(6,"Progression Analyzer",l)
    end
    do
        local lp=a.loops or {}
        local l={}
        for i,c in ipairs(lp.detectedLoops or {}) do if i>3 then break end;l[#l+1]={("%s · %d vòng%s"):format(table.concat(c.roles," → "),c.completedIterations,c.isCoreLoopCandidate and " · CORE?" or ""),c.isCoreLoopCandidate and "ok" or "text"} end
        for _,d in ipairs(lp.declaredLoops or {}) do l[#l+1]={("Khai báo %s: %s"):format(d.id,d.status),d.status=="VERIFIED" and "ok" or "warn"} end
        if #l==0 then l[1]={"Chưa đủ chuỗi gọi lặp lại để nhận diện vòng lặp.","muted"} end
        card(7,"Gameplay Loop Analyzer",l)
    end
    do
        local rv=a.ruleValidation or {}
        local s=rv.summary or {}
        local total=0
        for _,v in pairs(s) do total=total+v end
        card(8,"Rule Validation Engine",{{("PASS %d · FAIL %d · NO DATA %d · BLOCKED %d · UNVERIFIABLE %d"):format(s.PASS or 0,s.FAIL or 0,s["NO DATA"] or 0,s.BLOCKED or 0,s.UNVERIFIABLE or 0),(s.FAIL or 0)>0 and "bad" or "text"},
            {("Spec: %s · rule cũ: %s"):format(tostring(spec.status),tostring(rv.legacyRulesStatus)),"muted"}},total>0 and ((s.PASS or 0)/total*100) or nil)
    end
    do
        local f=a.dataFilter or {}
        local parts={}
        for _,b in ipairs(f.buckets or {}) do parts[#parts+1]=b.bucket..":"..b.records end
        card(9,"Smart Data Filtering",{{table.concat(parts," · "),"text"},{("Sự kiện giá trị thấp (hiệu ứng/asset/world): %.0f%%"):format(((f.events and f.events.lowValueShare) or 0)*100),"muted"}})
    end
    do
        local p=a.performance or {}
        local nw=p.now or {}
        local last=p.scans and p.scans[#p.scans]
        local me=p.missedEvents or {}
        card(10,"Performance Profiler",{{("FPS %s (min %s) · Lua heap %s KB · tổng %s MB"):format(tostring(nw.fpsLast60s),tostring(nw.fpsMinRecorded),tostring(nw.luaHeapKb),tostring(nw.totalMemoryMb)),"text"},
            {last and ("Lần quét gần nhất %ss · %d khung hình >50ms"):format(tostring(last.totalSeconds),last.hitchFramesOver50ms or 0) or "Chưa có lần quét được đo","muted"},
            {("Bỏ sót: raw %s · không đo được %s · module %s"):format(tostring(me.remoteRawCallsDroppedCurrentSegment),tostring(me.remoteCallsNotObserved),tostring(me.moduleCallsDropped)),"muted"}})
    end
    do
        local v2=db and db.v2
        local issues=v2 and v2.issues or {}
        local bad=0
        for _,i in ipairs(issues) do if i.severity~="info" then bad=bad+1 end end
        card(11,"Master Database V2",{{v2 and ("Version %d · hash %s · %d trùng nội dung đã loại"):format(v2.version,tostring(v2.lastHash),v2.contentDuplicatesRemoved or 0) or "Chưa hợp nhất","text"},
            {("%d vấn đề nhất quán (%d cần xem)"):format(#issues,bad),bad>0 and "warn" or "ok"}})
    end
    card(12,"AI Report Generator",{{"Bấm AI REPORT: ghi RUM_AI_REPORT_<Place>_<session>.md + .json","muted"}})
    return cards
end

return M
end)()
V7.tickHook=V9.onTick

