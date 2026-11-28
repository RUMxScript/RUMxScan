-- =====================================================================
-- RUM UNIFY (V10.3): MOT bao cao thong nhat theo tung co che gameplay.
--   Gop: ho so co che (V7/V8M: 7 lop) + 12 he thong V9 + phan tich sau + kien thuc AI. Khong quet/xu ly lai: chi doc ket qua da co.
--   Kiem chung bang chung: moi tham chieu (remote, khoa state) doi chieu voi kiem ke/ST that; thieu du lieu thanh khoang trong cu the.
--   Ket luan: SUPPORTED / PARTIAL / INSUFFICIENT (quy tac cong khai, khong phai chung minh logic server).
-- =====================================================================
RUM.Unify=(function()
local UF={VERSION="1.2",last=nil}
local function fingerprint(t)
    local u=RUM.Util
    if u and u.hash and u.stable then return tostring(u.hash(u.stable(t))) end
    return table.concat(t[1],",").."#"..table.concat(t[2],",").."#"..table.concat(t[3],",")
end
local LEDGER_MECH_CAP,LEDGER_VER_CAP,LEDGER_SID_CAP=80,6,8
UF.ledger={schema=1,mech={},order={}}
local function lastSeg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
local function low(s) return tostring(s or ""):lower() end
local function cap(list,n) local o={} for i=1,math.min(n,#list) do o[i]=list[i] end return o end
UF.STAGES={"Action","Input","Result","StateAfter","Failure","Cost","Reward","Duration"}
-- cau hoi playtest cho tung giai doan con thieu (dung chung voi V10: khong lap lai bang yeu cau)
UF.STAGE_REQ={
    Action={"Thực hiện hành động của hệ thống này trong game ít nhất 3 lần",3},
    Result={"Lặp lại hành động và chờ kết quả hiển thị; để ● REC chạy suốt",3},
    StateAfter={"Làm hành động khi REC đang bật để ghi giá trị trạng thái trước/sau",3},
    Failure={"Thử hành động khi KHÔNG đủ điều kiện (thiếu tài nguyên/đang hồi) ít nhất 2 lần",2},
    Input={"Thực hiện hành động với ít nhất 2 lựa chọn tham số khác nhau (ví dụ item/ô khác nhau)",2},
    Cost={"Thực hiện hành động có tốn tài nguyên và ghi lại số dư trước/sau",3},
    Reward={"Hoàn thành hành động cho phần thưởng ít nhất 3 lần và ghi lại số nhận được",3},
    Duration={"Ghi lại thời gian từ lúc bắt đầu đến khi hoàn tất hành động ít nhất 3 lần",3},
}
local VERDICT_RANK={SUPPORTED=1,PARTIAL=2,INSUFFICIENT=3}

local function remotesOf(it)
    local out,seen={}, {}
    local f=it.fields and it.fields.Action
    if f and type(f.value)=="table" then
        for _,x in ipairs(f.value) do
            local p=type(x)=="table" and x.path or (type(x)=="string" and x or nil)
            if type(p)=="string" and not seen[p] and #out<12 then seen[p]=true;out[#out+1]=p end
        end
    end
    return out
end
local function stageStatus(it,name)
    local f=it.fields and it.fields[name]
    return f and f.status or "Missing"
end

-- ghi so tich luy (idempotent theo sessionId; gioi han so co che / phien ban / phien de bo nho on dinh)
function UF.ledgerRecord(ledger,m,sid,ver,union,grade,verdict,fpi)
    local sys=tostring(m.system)
    local lm=ledger.mech[sys]
    if not lm then
        lm={versions={},vorder={}}
        ledger.mech[sys]=lm;ledger.order[#ledger.order+1]=sys
        while #ledger.order>LEDGER_MECH_CAP do ledger.mech[table.remove(ledger.order,1)]=nil end
    end
    local e=lm.versions[ver]
    if not e then
        e={stages={},sessions=0,sids={},sidOrder={},formulas={}}
        lm.versions[ver]=e;lm.vorder[#lm.vorder+1]=ver
        while #lm.vorder>LEDGER_VER_CAP do lm.versions[table.remove(lm.vorder,1)]=nil end
    end
    if fpi and e.fp and e.fp~=fpi.fp then e.stages={};e.formulas={};e.sessions=0;e.sids={};e.sidOrder={} end   -- co che da doi: bo kien thuc cu
    if fpi then e.fp=fpi.fp;e.remotes=fpi.remotes;e.keys=fpi.keys end
    for st in pairs(union) do e.stages[st]=true end
    e.grade=grade;e.verdict=verdict
    if not e.sids[sid] then
        e.sids[sid]=true;e.sidOrder[#e.sidOrder+1]=sid;e.sessions=e.sessions+1
        while #e.sidOrder>LEDGER_SID_CAP do e.sids[table.remove(e.sidOrder,1)]=nil end
    end
    for _,f in ipairs(m.logic and m.logic.formulas or {}) do
        e.formulas[lastSeg(f.remote).."|"..tostring(f.key)]={kind=f.kind,slope=f.slope,value=f.value,sid=sid}
    end
end

function UF.build(o)
    local items=o.items or {}
    local a=o.a or {}
    local deep=o.deep or {}
    local ST=o.ST
    local intel=o.intel or {}
    local IN=RUM.Intel
    local invPath,invName={}, {}
    for _,e in pairs(o.remotes or {}) do
        if type(e)=="table" and e.inventory and e.path then invPath[e.path]=true;invName[lastSeg(e.path)]=true end
    end
    -- chi muc: remote -> co che
    local mechs,byPath,byName={}, {}, {}
    for _,it in ipairs(items) do
        local m={system=it.system,group=it.group,status=it.status,readiness=it.readiness,score=it.score or 0,
            remotes=remotesOf(it),stages={},stateKeys={},correlations={},contradictions={},economy={},stateMachines={},progression={},rules={},claims={},loops={},gaps={},requests={},anomalies={}}
        local nObs=0
        for _,s in ipairs(UF.STAGES) do
            local st=stageStatus(it,s)
            m.stages[s]=st
            if st=="Observed" then nObs=nObs+1 end
        end
        m.completeness=math.floor(nObs/#UF.STAGES*100+0.5)/100
        local ev=it.fields and it.fields.Evidence and it.fields.Evidence.value or {}
        m.evidence={records=ev.records,scripts=ev.scripts,observedRemotes=ev.observedRemotes,outcomesChanged=ev.outcomesChanged}
        for _,k in ipairs(type(ev.stateKeysLinked)=="table" and ev.stateKeysLinked or {}) do if #m.stateKeys<12 then m.stateKeys[#m.stateKeys+1]=tostring(k) end end
        m.keySet={}
        for _,k in ipairs(m.stateKeys) do m.keySet[k]=true end
        m.pathSet,m.nameSet={}, {}
        for _,r in ipairs(m.remotes) do
            m.pathSet[r]=true;m.nameSet[lastSeg(r)]=true
            byPath[r]=byPath[r] or {};byPath[r][#byPath[r]+1]=m
            local n=lastSeg(r)
            byName[n]=byName[n] or {};byName[n][#byName[n]+1]=m
        end
        mechs[#mechs+1]=m
    end
    local function owners(remote)
        if byPath[remote] then return byPath[remote] end
        return byName[lastSeg(remote)] or {}
    end
    local unassigned={correlations={},remotes={}}
    local unSeen={}
    -- tuong quan / mau thuan (phan tich sau)
    for _,c in ipairs(deep.correlations or {}) do
        local own=owners(c.remote)
        for _,m in ipairs(own) do if #m.correlations<8 then m.correlations[#m.correlations+1]=c end end
        if #own==0 then
            if #unassigned.correlations<10 then unassigned.correlations[#unassigned.correlations+1]={remote=lastSeg(c.remote),key=c.key,grade=c.confidence and c.confidence.grade,hits=c.hits,calls=c.calls,ambient=c.ambient} end
            local n=lastSeg(c.remote)
            if not unSeen[n] then unSeen[n]=true;unassigned.remotes[#unassigned.remotes+1]=n end
        end
    end
    for _,c in ipairs(deep.contradictions or {}) do
        for _,m in ipairs(owners(c.remote)) do if #m.contradictions<4 then m.contradictions[#m.contradictions+1]=c end end
    end
    -- bat thuong (Playtest) gan theo remote/khoa so huu
    for _,an in ipairs(intel.anomalies or {}) do
        local hit,any={}, false
        if an.remote then for _,m in ipairs(owners(an.remote)) do hit[m]=true;any=true end end
        if an.key then for _,m in ipairs(mechs) do if m.keySet[tostring(an.key)] then hit[m]=true;any=true end end end
        for _,m in ipairs(mechs) do if hit[m] and #m.anomalies<4 then m.anomalies[#m.anomalies+1]=an end end
        if not any then
            unassigned.anomalies=unassigned.anomalies or {}
            if #unassigned.anomalies<8 then unassigned.anomalies[#unassigned.anomalies+1]={type=an.type,remote=an.remote and lastSeg(an.remote) or nil,key=an.key,severity=an.severity} end
        end
    end
    -- cong thuc / thoi gian hoi (phan tich sau) gan theo remote so huu
    for _,f in ipairs(deep.formulas or {}) do
        for _,m in ipairs(owners(tostring(f.remote))) do
            m.logic=m.logic or {formulas={},cooldowns={}}
            if #m.logic.formulas<4 then m.logic.formulas[#m.logic.formulas+1]=f end
        end
    end
    for _,f in ipairs(deep.cooldowns or {}) do
        for _,m in ipairs(owners(tostring(f.remote))) do
            m.logic=m.logic or {formulas={},cooldowns={}}
            if #m.logic.cooldowns<4 then m.logic.cooldowns[#m.logic.cooldowns+1]=f end
        end
    end
    -- kinh te
    for _,r in ipairs((a.economy and a.economy.resources) or {}) do
        local hit={}
        for _,f in ipairs(r.faucets or {}) do for _,m in ipairs(owners(tostring(f.remote))) do hit[m]=true end end
        for _,f in ipairs(r.sinks or {}) do for _,m in ipairs(owners(tostring(f.remote))) do hit[m]=true end end
        for _,m in ipairs(mechs) do if m.keySet[tostring(r.key)] then hit[m]=true end end
        for m in pairs(hit) do
            if #m.economy<4 then m.economy[#m.economy+1]={key=r.key,earnPerMin=r.ratesPerMinute and r.ratesPerMinute.earn,spendPerMin=r.ratesPerMinute and r.ratesPerMinute.spend,sinkToFaucet=r.sinkToFaucetRatio,flags=r.flags} end
        end
    end
    -- may trang thai tu dong
    for _,sm in ipairs((a.stateMachines and a.stateMachines.auto) or {}) do
        local hit={}
        for _,m in ipairs(mechs) do if m.keySet[tostring(sm.key)] then hit[m]=true end end
        for _,t in ipairs(sm.transitions or {}) do
            for _,cz in ipairs(t.causes or {}) do for _,m in ipairs(owners(tostring(cz.remote))) do hit[m]=true end end
        end
        for m in pairs(hit) do
            if #m.stateMachines<3 then
                local tr={}
                for i,t in ipairs(sm.transitions or {}) do if i<=4 then tr[#tr+1]=("%s->%s x%s"):format(tostring(t.from),tostring(t.to),tostring(t.count)) end end
                m.stateMachines[#m.stateMachines+1]={key=sm.key,transitions=tr}
            end
        end
    end
    -- tien trinh
    for _,t in ipairs((a.progression and a.progression.tracks) or {}) do
        for _,m in ipairs(mechs) do
            if m.keySet[tostring(t.key)] and #m.progression<3 then m.progression[#m.progression+1]={key=t.key,role=t.role,increases=t.increases} end
        end
    end
    -- rule
    for _,r in ipairs((a.ruleValidation and a.ruleValidation.results) or {}) do
        local id=low(r.id)
        for _,m in ipairs(mechs) do
            local hitR=(#low(m.system)>=3 and id:find(low(m.system),1,true)~=nil)
            if not hitR then for n in pairs(m.nameSet) do if #n>=3 and id:find(low(n),1,true) then hitR=true;break end end end
            if hitR and #m.rules<5 then m.rules[#m.rules+1]={id=r.id,verdict=r.verdict,samples=r.samples} end
        end
    end
    -- tuyen bo bang chung V9
    for _,c in ipairs((a.evidence and a.evidence.claims) or {}) do
        if c.remote then
            for _,m in ipairs(owners(tostring(c.remote))) do
                if #m.claims<5 then m.claims[#m.claims+1]={claim=c.claim,class=c.class,observed=c.observed,outcomes=c.outcomes} end
            end
        end
    end
    -- vong lap
    for _,l in ipairs((a.loops and a.loops.detectedLoops) or {}) do
        local joined=low(table.concat(l.steps or {}," "))
        for _,m in ipairs(mechs) do
            local hitL=false
            for n in pairs(m.nameSet) do if #n>=3 and joined:find(low(n),1,true) then hitL=true;break end end
            if hitL and #m.loops<2 then m.loops[#m.loops+1]={steps=table.concat(l.steps or {}," -> "),iterations=l.completedIterations,core=l.isCoreLoopCandidate} end
        end
    end
    -- do phu / khoang trong dung chung voi phan tich sau
    local cov=deep.coverage or {}
    local uncalled,single={}, {}
    for _,n in ipairs(cov.uncalled or {}) do uncalled[n]=true end
    for _,n in ipairs(cov.singleVariant or {}) do single[n]=true end
    -- so tich luy: doi chieu voi cac phien truoc CUNG phien ban game
    local ledger=o.ledger
    local ver=tostring(o.placeVersion or "?")
    local sid=o.sessionId and tostring(o.sessionId) or nil
    local function prevEntry(system)
        local lm=ledger and ledger.mech and ledger.mech[tostring(system)]
        return lm and lm.versions and lm.versions[ver] or nil
    end
    -- kiem chung + khoang trong + ket luan
    local totalRefs,okRefs=0,0
    local gapCount={}
    for _,m in ipairs(mechs) do
        local refs,ok,bad=0,0,{}
        for _,r in ipairs(m.remotes) do
            refs=refs+1
            if invPath[r] or invName[lastSeg(r)] then ok=ok+1 else bad[#bad+1]="remote_not_in_inventory:"..lastSeg(r) end
        end
        for _,k in ipairs(m.stateKeys) do
            refs=refs+1
            if ST and ST.keys and ST.keys[k] then ok=ok+1 else bad[#bad+1]="state_key_not_captured:"..k end
        end
        m.verification={refs=refs,ok=ok,problems=cap(bad,6)}
        totalRefs=totalRefs+refs;okRefs=okRefs+ok
        -- field/system: cung khoa voi bang yeu cau playtest cua V10 va do phu cua phan tich sau => khong tao yeu cau trung
        local function gap(code,detail,fix,minS,field,system)
            m.gaps[#m.gaps+1]={code=code,detail=detail}
            gapCount[code]=(gapCount[code] or 0)+1
            if fix then m.requests[#m.requests+1]={code=code,field=field or code,system=system,instruction=fix,minSamples=minS or 3,observe=cap(m.remotes,3)} end
        end
        local prev=prevEntry(m.system)
        local rn,kk,ff={}, {}, {}
        for _,p in ipairs(m.remotes) do rn[#rn+1]=lastSeg(p) end
        for _,k in ipairs(m.stateKeys) do kk[#kk+1]=k end
        for _,f in ipairs(m.logic and m.logic.formulas or {}) do ff[#ff+1]=lastSeg(f.remote).."|"..tostring(f.key).."|"..tostring(f.kind) end
        table.sort(rn);table.sort(kk);table.sort(ff)
        local fp=fingerprint({rn,kk,ff})
        local evo={status="new"}
        local lmx=ledger and ledger.mech and ledger.mech[tostring(m.system)]
        if prev and prev.fp and prev.fp~=fp then
            evo={status="changed_within_version",previousFingerprint=prev.fp}
            prev=nil       -- ket qua cu khong con hop le voi co che da doi: khong mang giai doan cu
        elseif prev then evo={status="stable"}
        elseif lmx and lmx.vorder then
            local pv
            for i=#lmx.vorder,1,-1 do if lmx.vorder[i]~=ver then pv=lmx.versions[lmx.vorder[i]];evo.previousVersion=lmx.vorder[i];break end end
            if pv then
                local function diff(a,b) local sa={} for _,x in ipairs(a or {}) do sa[x]=true end local o2={} for _,x in ipairs(b) do if not sa[x] then o2[#o2+1]=x end end return o2 end
                local added,removed=diff(pv.remotes,rn),diff(rn,pv.remotes or {})
                local kadd,krem=diff(pv.keys,kk),diff(kk,pv.keys or {})
                local vchg={}
                for _,f in ipairs(m.logic and m.logic.formulas or {}) do
                    local pf=pv.formulas and pv.formulas[lastSeg(f.remote).."|"..tostring(f.key)]
                    if pf and (pf.kind~=f.kind or math.abs((pf.slope or pf.value or 0)-(f.slope or f.value or 0))>1e-6) then vchg[#vchg+1]=lastSeg(f.remote).."→"..tostring(f.key) end
                end
                if pv.fp~=fp or #vchg>0 then evo={status="evolved",previousVersion=evo.previousVersion,remotesAdded=cap(added,6),remotesRemoved=cap(removed,6),keysAdded=cap(kadd,6),keysRemoved=cap(krem,6),formulasChanged=cap(vchg,4)}
                else evo={status="stable_across_versions",previousVersion=evo.previousVersion} end
            end
        end
        m.carried={}
        for _,s in ipairs(UF.STAGES) do
            if m.stages[s]=="Missing" or m.stages[s]=="Unavailable" then
                if prev and prev.stages and prev.stages[s] then
                    m.carried[#m.carried+1]=s      -- da quan sat o phien truoc cung phien ban: khong xin lai
                else
                    local rq=UF.STAGE_REQ[s]
                    gap("stage_missing:"..s,("Chưa có dữ liệu giai đoạn %s."):format(s),rq and rq[1] or nil,rq and rq[2] or 3,s)
                end
            end
        end
        for _,b in ipairs(bad) do gap("bad_reference",b,nil) end
        local real,ambientOnly=0,0
        local bestGrade,bestScore
        for _,c in ipairs(m.correlations) do
            if c.ambient then ambientOnly=ambientOnly+1 else
                real=real+1
                if c.confidence and (not bestScore or c.confidence.score>bestScore) then bestScore=c.confidence.score;bestGrade=c.confidence.grade end
            end
        end
        m.confidence=bestGrade and {grade=bestGrade,score=bestScore} or nil
        local changed=(m.evidence.outcomesChanged or 0)>0 or m.stages.StateAfter=="Observed"
        if #m.remotes>0 and changed and real==0 then
            gap("no_attribution",ambientOnly>0 and "Trạng thái đổi nhưng chỉ khớp khóa 'nền' (nhiễu)." or "Trạng thái đổi nhưng không gắn được vào lần gọi nào (gọi đồng thời hoặc thiếu mẫu).",
                "Lặp hành động cách quãng (≥1s, không thao tác khác) để tách tác động ra khỏi nền.",3)
        end
        if #m.contradictions>0 then
            gap("hidden_condition",("%d cặp Remote→khóa không nhất quán (có/không đổi)."):format(#m.contradictions),
                "Thử hành động ở các mức tài nguyên/trạng thái khác nhau để lộ điều kiện ẩn.",4)
        end
        local maxCalls=0
        for _,c in ipairs(m.correlations) do if (c.calls or 0)>maxCalls then maxCalls=c.calls end end
        if real>0 and maxCalls<3 then gap("low_samples",("Chỉ %d lần gọi cho tương quan mạnh nhất (<3)."):format(maxCalls),"Lặp hành động ít nhất 3 lần.",3) end
        for _,r in ipairs(m.remotes) do
            local n=lastSeg(r)
            if uncalled[n] then gap("remote_uncalled",n.." chưa được gọi khi Record.",("Remote '%s' chua duoc goi khi Record: thuc hien hanh dong lien quan roi REC lai."):format(n),3,"uncalled:"..n,"coverage") end
            if single[n] then gap("single_variant",n.." chỉ có 1 biến thể tham số.",("Remote '%s' chi co 1 bien the tham so: thu thay doi so luong/loai (vd mua 1 va nhieu) de lo dieu kien."):format(n),3,"onevariant:"..n,"coverage") end
        end
        local contradictedHard=false
        for _,c in ipairs(m.rules) do if c.verdict=="FAIL" then contradictedHard=true end end
        if contradictedHard then gap("rule_failed","Có rule đặc tả bị FAIL.",nil) end
        -- doi chieu cheo giua cac nguon: mau thuan => ha ket luan
        m.conflicts={}
        local function conflict(code,detail)
            m.conflicts[#m.conflicts+1]={code=code,detail=detail}
            gap("conflict:"..code,detail,nil)
        end
        local econ={}
        for _,e in ipairs(m.economy) do econ[tostring(e.key)]=e end
        for _,f in ipairs(m.logic and m.logic.formulas or {}) do
            local neg=(f.kind=="constant" and f.value<0) or (f.slope and f.slope<0)
            local e=econ[tostring(f.key)]
            if neg and e and (tonumber(e.spendPerMin) or 0)==0 then
                conflict("formula_without_sink",("Công thức làm GIẢM %s nhưng bảng kinh tế không ghi nhận chi tiêu."):format(tostring(f.key)))
            end
            for _,c in ipairs(m.contradictions) do
                if tostring(c.key)==tostring(f.key) and lastSeg(c.remote)==lastSeg(f.remote) then
                    conflict("formula_unstable",("Công thức %s→%s có lần gọi KHÔNG đổi state (mâu thuẫn)."):format(lastSeg(f.remote),tostring(f.key)))
                    break
                end
            end
        end
        do
            local prior=(prev and prev.sessions) or 0
            local seenS=prev and prev.sids and sid and prev.sids[sid]
            m.history={sessions=prior+((sid and not seenS) and 1 or 0)}
        end
        if IN then
            local okEv,ev=pcall(IN.evidence,m,{spec=o.spec,ST=ST})
            if okEv and type(ev)=="table" then
                m.evidenceIntel=ev
                for _,d in ipairs(ev.disagreements) do conflict("source_disagreement",d) end
            end
        end
        for _,an in ipairs(m.anomalies) do
            if an.severity=="high" then conflict("anomaly_"..an.type,an.detail);break end
        end
        local rulePass=false
        for _,c in ipairs(m.rules) do if c.verdict=="PASS" then rulePass=true end end
        if rulePass and #m.contradictions>0 then conflict("rule_pass_but_inconsistent","Rule PASS nhưng dữ liệu Remote→state không nhất quán.") end
        if m.stages.Action=="Observed" and m.evidence.observedRemotes==0 then conflict("action_without_valid_calls","Giai đoạn Action ghi Observed nhưng không có lần gọi remote nào được quan sát.") end
        local verdict
        if #m.remotes==0 or m.stages.Action~="Observed" then verdict="INSUFFICIENT"
        elseif m.stages.Result=="Observed" and m.stages.StateAfter=="Observed" and real>0 and (bestGrade=="A" or bestGrade=="B")
            and #m.contradictions==0 and #bad==0 and not contradictedHard and #m.conflicts==0 and (not m.evidenceIntel or m.evidenceIntel.level=="MULTI") then verdict="SUPPORTED"
        else verdict="PARTIAL" end
        m.verdict=verdict
        -- tich luy: hop cac giai doan da quan sat qua cac phien (cung phien ban), tinh ket luan tich luy
        local union={}
        local priorSessions=0
        local priorBest
        local priorVerdict
        if prev then
            for st in pairs(prev.stages or {}) do union[st]=true end
            priorSessions=prev.sessions or 0
            priorBest=prev.grade
            priorVerdict=prev.verdict
        end
        for _,s in ipairs(UF.STAGES) do if m.stages[s]=="Observed" then union[s]=true end end
        local bestAcc=bestGrade
        local rank={A=1,B=2,C=3,D=4}
        if priorBest and (not bestAcc or (rank[priorBest] or 9)<(rank[bestAcc] or 9)) then bestAcc=priorBest end
        local verdictAcc=verdict
        if verdict=="PARTIAL" and #m.remotes>0 and union.Action and union.Result and union.StateAfter and (bestAcc=="A" or bestAcc=="B")
            and #m.contradictions==0 and #bad==0 and not contradictedHard and #m.conflicts==0 then verdictAcc="SUPPORTED" end
        if verdict=="INSUFFICIENT" and #m.remotes>0 and union.Action then verdictAcc="PARTIAL" end
        local newStages={}
        for st in pairs(union) do if not (prev and prev.stages and prev.stages[st]) then newStages[#newStages+1]=st end end
        table.sort(newStages)
        local seen=prev and prev.sids and sid and prev.sids[sid]
        m.verdictAccumulated=verdictAcc
        m.history={sessions=priorSessions+((sid and not seen) and 1 or 0),stagesAccumulated=0,newStages=newStages,previousVerdict=priorVerdict,
            verdictChanged=priorVerdict~=nil and priorVerdict~=verdict or nil,placeVersion=ver,evolution=evo}
        if IN then
            local okRc,rc=pcall(IN.rootCause,m,m.anomalies)
            if okRc then m.rootCauses=rc end
        end
        do   -- do bat dinh tong hop: sai so cong thuc/thoi gian hoi, muc day du cua bang chung
            local worst,limited=nil,0
            for _,f in ipairs(m.logic and m.logic.formulas or {}) do
                local u=f.uncertainty
                if u then
                    if u.completeness=="limited" then limited=limited+1 end
                    if u.relWidth and (not worst or u.relWidth>worst) then worst=u.relWidth end
                end
            end
            for _,f in ipairs(m.logic and m.logic.cooldowns or {}) do
                if f.uncertainty and f.uncertainty.completeness=="limited" then limited=limited+1 end
            end
            local minS
            for _,c in ipairs(m.correlations) do if not c.ambient and (not minS or (c.calls or 0)<minS) then minS=c.calls or 0 end end
            m.uncertainty={stageCompleteness=m.completeness,evidenceLevel=m.evidenceIntel and m.evidenceIntel.level or nil,
                worstFormulaRelWidth=worst,limitedLogic=limited,minCorrelationSamples=minS,
                reliability=(verdict=="SUPPORTED" and limited==0 and (minS or 0)>=5) and "HIGH" or ((verdict~="INSUFFICIENT" and (minS or 0)>=3) and "MEDIUM" or "LOW")}
        end
        for _ in pairs(union) do m.history.stagesAccumulated=m.history.stagesAccumulated+1 end
        if prev and m.logic then
            local ch={}
            for _,f in ipairs(m.logic.formulas) do
                local pf=prev.formulas and prev.formulas[lastSeg(f.remote).."|"..tostring(f.key)]
                if pf and (pf.kind~=f.kind or math.abs((pf.slope or pf.value or 0)-(f.slope or f.value or 0))>1e-6) then
                    ch[#ch+1]=("công thức %s→%s đổi so với phiên trước"):format(lastSeg(f.remote),tostring(f.key))
                end
            end
            if #ch>0 then m.history.changes=ch end
        end
        if ledger and sid then UF.ledgerRecord(ledger,m,sid,ver,union,bestAcc,verdict,{fp=fp,remotes=rn,keys=kk}) end
        m.keySet,m.pathSet,m.nameSet=nil,nil,nil
        m.gaps=cap(m.gaps,12);m.requests=cap(m.requests,10)
    end
    -- thu tu yeu cau playtest theo ho so thich nghi (the loai)
    local prio={}
    for i,st in ipairs(intel.plan and intel.plan.priorityStages or {}) do prio[st]=i end
    for _,m in ipairs(mechs) do
        for i,q in ipairs(m.requests) do q._i=i end
        table.sort(m.requests,function(a,b)
            local pa,pb=prio[a.field] or 99,prio[b.field] or 99
            if pa~=pb then return pa<pb end
            return a._i<b._i
        end)
        for _,q in ipairs(m.requests) do q._i=nil end
    end
    -- anh huong giua he thong + lan truyen do tin cay
    local cross
    if IN then
        local okC,cr=pcall(IN.cross,mechs)
        if okC then cross=cr end
    end
    for _,rk in ipairs(cross and cross.propagationRisks or {}) do
        for _,m in ipairs(mechs) do
            if tostring(m.system)==tostring(rk.system) and m.verdict=="SUPPORTED" then
                m.verdict="PARTIAL"
                m.conflicts[#m.conflicts+1]={code="depends_on_unverified",detail=rk.detail}
                m.gaps[#m.gaps+1]={code="conflict:depends_on_unverified",detail=rk.detail}
                gapCount["conflict:depends_on_unverified"]=(gapCount["conflict:depends_on_unverified"] or 0)+1
            end
        end
    end
    -- tien hoa kien thuc: co che moi / da doi / bien mat so voi phien ban truoc
    local evolution={placeVersion=ver,previousVersion=ledger and ledger.lastVersion~=ver and ledger.lastVersion or nil,evolved={},changedWithinVersion={},new={},removed={}}
    for _,m in ipairs(mechs) do
        local e=m.history and m.history.evolution
        if e then
            if e.status=="evolved" then evolution.evolved[#evolution.evolved+1]={system=m.system,remotesAdded=e.remotesAdded,remotesRemoved=e.remotesRemoved,keysAdded=e.keysAdded,keysRemoved=e.keysRemoved,formulasChanged=e.formulasChanged}
            elseif e.status=="changed_within_version" then evolution.changedWithinVersion[#evolution.changedWithinVersion+1]=m.system
            elseif e.status=="new" and ledger and ledger.lastVersion~=nil and ledger.lastVersion~=ver then evolution.new[#evolution.new+1]=m.system end
        end
    end
    if ledger and evolution.previousVersion then
        local now={}
        for _,m in ipairs(mechs) do now[tostring(m.system)]=true end
        for sys,lmx in pairs(ledger.mech) do
            if not now[sys] and lmx.versions and lmx.versions[evolution.previousVersion] then evolution.removed[#evolution.removed+1]=sys end
        end
        table.sort(evolution.removed)
    end
    evolution.evolved=cap(evolution.evolved,10);evolution.removed=cap(evolution.removed,10)
    if ledger and sid then ledger.lastVersion=ver end
    table.sort(mechs,function(x,y)
        if VERDICT_RANK[x.verdict]~=VERDICT_RANK[y.verdict] then return VERDICT_RANK[x.verdict]<VERDICT_RANK[y.verdict] end
        if x.completeness~=y.completeness then return x.completeness>y.completeness end
        return tostring(x.system)<tostring(y.system)
    end)
    local counts={SUPPORTED=0,PARTIAL=0,INSUFFICIENT=0}
    for _,m in ipairs(mechs) do counts[m.verdict]=counts[m.verdict]+1 end
    local top={}
    for code,n in pairs(gapCount) do top[#top+1]={code=code,mechanisms=n} end
    table.sort(top,function(x,y) if x.mechanisms~=y.mechanisms then return x.mechanisms>y.mechanisms end return x.code<y.code end)
    local rep={schema="RUM_UNIFIED_REPORT_V1",version=UF.VERSION,
        basis={mechanisms=#mechs,deep=deep.basis,v9=a.basis,refsChecked=totalRefs,refsVerified=okRefs},
        summary={counts=counts,topGaps=cap(top,8),unassignedRemotes=cap(unassigned.remotes,15)},
        mechanisms=mechs,unassigned=unassigned,
        intel={plan=intel.plan,anomalies=cap(intel.anomalies or {},20),logic=intel.logic,cross=cross,evolution=evolution,v8mRegression=intel.v8mRegression,v8mEvidence=intel.v8mEvidence,runtime=intel.runtime,integrity=intel.integrity,properties=intel.properties,dataQuality=intel.dataQuality,comm=intel.comm,timeline=intel.timeline,correlate=intel.correlate,errors=intel.errors,explorer=intel.explorer,changes=intel.changes,perf=intel.perf,references=intel.references,periodic=intel.periodic,stateSeries=intel.stateSeries,remoteDetails=intel.remoteDetails,coverage=intel.coverage,protocol=intel.protocol,causal=intel.causal,replay=intel.replay,reliability=intel.reliability,remoteInspector=intel.remoteInspector,remoteLog=intel.remoteLog,attribution=intel.attribution,sequences=intel.sequences,behavior=intel.behavior,validation=intel.validation,capture=intel.capture,argSchema=intel.argSchema,verify=intel.verify,disk=intel.disk,schemaEvolution=intel.schemaEvolution,smart=intel.smart,advisor=intel.advisor,sessionCompare=intel.sessionCompare},
        rules={"Moi ket luan la tuong quan quan sat phia client; khong chung minh logic server.",
            "SUPPORTED = da quan sat Action+Result+StateAfter, co tuong quan hang A/B, khong mau thuan, moi tham chieu da kiem chung.",
            "INSUFFICIENT = chua quan sat hanh dong; PARTIAL = con khoang trong (xem gaps/requests).",
            "AI chi bo sung: khang dinh FACT cua AI bi ha xuong HYPOTHESIS neu RUM chua SUPPORTED."}}
    -- truy vet: moi co che / bat thuong -> call, state seq, snapshot goc (khong quet lai; chi doc calls/ST da co)
    if o.calls and RUM.Intel and RUM.Intel.trace then
        local okT,tr=pcall(RUM.Intel.trace,mechs,rep.intel.anomalies,o.calls,o.ST,o.sessionId)
        if okT then
            rep.intel.traces=tr
            local names={}
            for sys in pairs(tr.mechanisms or {}) do names[#names+1]=sys end
            table.sort(names,function(x,y) local a,b=tr.mechanisms[x].callCount,tr.mechanisms[y].callCount if a~=b then return a>b end return x<y end)
            local det={}
            for i=1,math.min(6,#names) do
                local okR,rs=pcall(RUM.Intel.resolve,tr.mechanisms[names[i]],o.calls,o.ST,6)
                if okR then det[names[i]]=rs end
            end
            rep.intel.traceDetails=det
        end
    end
    -- do thi bang chung Remote -> State -> Gameplay -> Finding (chi doc du lieu da co)
    if IN and IN.evidenceGraph then
        local okG,g,nn=pcall(IN.evidenceGraph,mechs,rep.intel.anomalies,o.calls,o.ST,{causal=intel.causal})
        if okG and type(g)=="table" then
            UF.lastGraph=g
            local okC,ch=pcall(IN.graphChains,g,12)
            rep.intel.evidenceGraph={nodes=nn,edges=#g.edges,chains=okC and ch or {}}
        end
    end
    -- dong thoi gian Remote -> State -> ket qua gameplay (gan co che)
    if IN and IN.remoteTimeline and o.calls then
        local okT2,tl=pcall(IN.remoteTimeline,o.calls,o.ST,mechs,{limit=60})
        if okT2 then rep.intel.remoteTimeline=tl end
    end
    UF.last=rep
    return rep
end

-- ban gon cho Analyst: thay the systemsSummary (cung noi dung, bo trung lap)
-- ban gon 1 co che (dung chung cho Analyst va Smart Context cua Developer/Reviewer)
function UF.compactMech(m)
    local rn,kk,corr,gaps={}, {}, {}, {}
    for j,p in ipairs(m.remotes) do if j<=4 then rn[#rn+1]=lastSeg(p) end end
    for j,k in ipairs(m.stateKeys) do if j<=4 then kk[#kk+1]=k end end
    for j,c in ipairs(m.correlations) do if j<=2 then corr[#corr+1]={remote=lastSeg(c.remote),key=c.key,hits=c.hits,calls=c.calls,grade=c.confidence and c.confidence.grade,ambient=c.ambient} end end
    for _,g in ipairs(m.gaps) do gaps[#gaps+1]=g.code end
    local lg
    if m.logic and (#m.logic.formulas>0 or #m.logic.cooldowns>0) then
        lg={formulas={},cooldowns={}}
        for j,f in ipairs(m.logic.formulas) do if j<=3 then lg.formulas[j]={remote=lastSeg(f.remote),key=f.key,kind=f.kind,model=f.model,from=f.from,slope=f.slope,intercept=f.intercept,value=f.value,coef=f.coef,levels=f.levels,ci=f.uncertainty and f.uncertainty.slopeCI,completeness=f.uncertainty and f.uncertainty.completeness} end end
        for j,f in ipairs(m.logic.cooldowns) do if j<=3 then lg.cooldowns[j]={remote=lastSeg(f.remote),afterSeconds=f.afterSeconds,lowerBound=f.lowerBound} end end
    end
    local cf
    if m.conflicts and #m.conflicts>0 then cf={} for _,c in ipairs(m.conflicts) do cf[#cf+1]=c.code end end
    return {system=m.system,group=m.group,verdict=m.verdict,accumulated=(m.verdictAccumulated~=m.verdict) and m.verdictAccumulated or nil,done=m.completeness,grade=m.confidence and m.confidence.grade,remotes=rn,stateKeys=kk,top=corr,gaps=gaps,rules=#m.rules,refs=m.verification and (m.verification.ok.."/"..m.verification.refs),
        logic=lg,conflicts=cf,sessions=m.history and m.history.sessions,carried=(m.carried and #m.carried>0) and m.carried or nil,
        evidence=m.evidenceIntel and {level=m.evidenceIntel.level,sources=m.evidenceIntel.independentSources,disagree=#m.evidenceIntel.disagreements>0 and m.evidenceIntel.disagreements or nil} or nil,
        rootCause=m.rootCauses and m.rootCauses[1] and {problem=m.rootCauses[1].problem,top=m.rootCauses[1].candidates[1] and m.rootCauses[1].candidates[1].cause} or nil,
        evolution=(m.history and m.history.evolution and m.history.evolution.status~="stable" and m.history.evolution.status~="new") and m.history.evolution.status or nil,
        anomalies=#m.anomalies>0 and #m.anomalies or nil,
        reliability=m.uncertainty and m.uncertainty.reliability or nil,formulaRelWidth=m.uncertainty and m.uncertainty.worstFormulaRelWidth or nil}
end

-- ban gon cho Analyst: thay the systemsSummary (cung noi dung, bo trung lap)
function UF.compact(rep)
    if type(rep)~="table" then return nil end
    local ms={}
    for i,m in ipairs(rep.mechanisms or {}) do
        if i>24 then break end
        ms[#ms+1]=UF.compactMech(m)
    end
    local it=rep.intel or {}
    local lg=it.logic
    local logicC
    if lg and lg.status=="analyzed" then
        logicC={counts=lg.counts,rootBlockers=cap(lg.rootBlockers or {},3),conflicts=cap(lg.conflicts or {},3),unreachable=cap(lg.unreachable or {},3),exceptions=cap(lg.exceptions or {},3),coverage=lg.coverage}
    end
    local an={}
    for i,a in ipairs(it.anomalies or {}) do if i<=6 then an[i]={type=a.type,severity=a.severity,remote=a.remote and lastSeg(a.remote) or nil,key=a.key,detail=a.detail} end end
    local cr=it.cross and {edges=cap(it.cross.edges or {},8),hubs=it.cross.hubs,cycles=it.cross.cycles,propagationRisks=cap(it.cross.propagationRisks or {},4)} or nil
    -- chat luong du lieu + co giao tiep + thay doi: ban gon, de AI ha do tin cay khi du lieu kem
    local commFlags={}
    for _,x in ipairs(it.comm and it.comm.items or {}) do
        if #x.flags>0 and #commFlags<6 then commFlags[#commFlags+1]={remote=lastSeg(x.remote),flags=x.flags,calls=x.calls} end
    end
    local dqC=it.dataQuality and {level=it.dataQuality.level,score=it.dataQuality.score,notes=it.dataQuality.notes} or nil
    local cvC=it.coverage and {completeness=it.coverage.completeness,level=it.coverage.level,gaps=(function() local o={} for i,g in ipairs(it.coverage.gaps or {}) do if i<=3 then o[#o+1]={code=g.code,detail=g.detail} end end return o end)()} or nil
    local prC=it.protocol and it.protocol.status=="OBSERVED_DIFF" and (it.protocol.changeTotal>0 or #it.protocol.newRemotes>0) and {versionChanged=it.protocol.versionChanged,changes=cap(it.protocol.changes or {},4),newRemotes=cap(it.protocol.newRemotes or {},4)} or nil
    local caC
    if it.causal then
        local o={}
        for _,x in ipairs(it.causal.results or {}) do if #o<4 and x.verdict~="insufficient_controls" then o[#o+1]={remote=lastSeg(x.remote),key=x.key,verdict=x.verdict,lift=x.lift,p=x.permutationP,periodicKeyConfound=x.periodicKeyConfound} end end
        if #o>0 then caC=o end
    end
    local rlC
    if it.reliability and it.reliability.status=="OBSERVED_DATA_CHECK" then
        local ac={}
        for i,a in ipairs(it.reliability.actions or {}) do if i<=3 then ac[i]=a.code end end
        rlC={score=it.reliability.score,level=it.reliability.level,grades=it.reliability.grades,unattributedStateShare=it.reliability.missedStateChanges and it.reliability.missedStateChanges.share,actions=#ac>0 and ac or nil}
    end
    local egC
    if it.evidenceGraph and #(it.evidenceGraph.chains or {})>0 then
        egC={}
        for i,c in ipairs(it.evidenceGraph.chains) do
            if i<=6 then egC[i]={remote=c.remote,key=c.key,system=c.system,hits=c.hits,of=c.of,confidence=c.confidence,causal=c.causal,findings=c.findings,ai=c.ai} end
        end
    end
    local bhC,sqC,atC,vlC
    if it.behavior and #(it.behavior.rules or {})>0 then
        bhC={}
        for i,r in ipairs(it.behavior.rules) do
            if i<=5 then bhC[i]={remote=lastSeg(r.remote),kind=r.kind,rule=r.cond,accuracy=r.accuracy,baseline=r.baseline,n=r.n,p=r.p,validation=r.validation} end
        end
    end
    if it.sequences and it.sequences.status=="OBSERVED_SEQUENCES" then
        local fq,pc={}, {}
        for i,f in ipairs(it.sequences.frequent or {}) do if i<=3 then fq[i]={sequence=f.sequence,count=f.count,probability=f.probability,regular=f.regular} end end
        for i,p in ipairs(it.sequences.preconditions or {}) do if i<=3 then pc[i]={remote=lastSeg(p.remote),requires=lastSeg(p.requires),lift=p.lift,validation=p.validation} end end
        if #fq>0 or #pc>0 then sqC={frequent=fq,preconditions=pc} end
    end
    if it.attribution and it.attribution.status=="OBSERVED_ATTRIBUTION" and #(it.attribution.edges or {})>0 then
        atC={exclusiveShare=it.attribution.exclusiveShare,ambiguous=it.attribution.ambiguous,unattributed=it.attribution.unattributed,edges={}}
        for i,e in ipairs(it.attribution.edges) do
            if i<=4 then atC.edges[i]={remote=lastSeg(e.remote),key=e.key,exclusive=e.exclusive,confirmed=e.confirmed,ambiguous=e.ambiguous,lag=e.lag and e.lag.median,direction=e.delta and e.delta.direction,strength=e.strength} end
        end
    end
    if it.validation and it.validation.status=="OBSERVED_VALIDATION" then
        vlC={verdict=it.validation.verdict,rules=it.validation.rules,reproduced=it.validation.reproduced,notReproduced=it.validation.notReproduced,flagged=cap(it.validation.flagged or {},3)}
    end
    local cpC
    if it.capture and it.capture.status=="OBSERVED_CAPTURE" then
        local codes={}
        for i,x in ipairs(it.capture.issues or {}) do if i<=3 then codes[i]=x.code end end
        cpC={level=it.capture.level,lossless=it.capture.lossless,verified=it.capture.verified,verification=it.capture.verification and it.capture.verification.status,hookVerified=it.capture.hookVerified,observedShare=it.capture.observedShare,executorGrade=it.capture.compat and it.capture.compat.grade,issues=#codes>0 and codes or nil}
    end
    local scC
    if it.schemaEvolution and ((it.schemaEvolution.changeTotal or 0)>0 or (it.schemaEvolution.withinSession and (it.schemaEvolution.withinSession.changeTotal or 0)>0)) then
        scC={status=it.schemaEvolution.status,changes=cap(it.schemaEvolution.changes or {},3),within=it.schemaEvolution.withinSession and it.schemaEvolution.withinSession.changeTotal or 0}
    end
    local smC
    if it.smart and it.smart.status=="OBSERVED_LINKS" then
        smC={}
        for i,l in ipairs(it.smart.links or {}) do if i<=3 then smC[i]={remote=lastSeg(l.remote),key=l.key,level=l.level,score=l.score,downgrades=#l.downgrades>0 and l.downgrades or nil} end end
    end
    local adC
    if it.advisor and #(it.advisor.suggestions or {})>0 then
        adC={}
        for i,x in ipairs(it.advisor.suggestions) do if i<=3 then adC[i]={target=x.target,scenario=x.scenario} end end
    end
    local dkC=it.disk and {diskOnly=it.disk.diskOnly,matched=it.disk.matched,dupDropped=it.disk.dupDropped,orderViolations=it.disk.orderViolations} or nil
    local rpC=it.replay and it.replay.status=="BEHAVIOR_CHANGED" and {changes=cap(it.replay.changes or {},3)} or nil
    local per=it.periodic
    local timingC=per and (#per.periodicKeys>0 or #per.timeGated>0 or #per.hitRateShift>0) and {periodicKeys=cap(per.periodicKeys,3),timeGated=cap(per.timeGated,3),hitRateShift=cap(per.hitRateShift,2),observableMaxPeriod=per.observableMaxPeriod} or nil
    local chg=it.changes
    local changesC=chg and chg.status=="OBSERVED_DIFF" and {added=chg.added,removed=chg.removed,changed=chg.changed,previousSession=chg.previousSession,versionChanged=chg.versionChanged,byProperty=cap(chg.byProperty or {},3)} or nil
    return {capture=cpC,diskToAnalysis=dkC,schemaEvolution=scC,smartLinks=smC,advice=adC,behavior=bhC,sequences=sqC,attribution=atC,validation=vlC,reliability=rlC,evidenceChains=egC,coverage=cvC,protocolChanges=prC,causal=caC,replayChanges=rpC,timing=timingC,dataQuality=dqC,commFlags=#commFlags>0 and commFlags or nil,changes=changesC,summary=rep.summary,mechanisms=ms,plan=it.plan and {genre=it.plan.genre,emphasis=it.plan.emphasis,priorityStages=it.plan.priorityStages} or nil,
        logic=logicC,anomalies=an,cross=cr,evolution=it.evolution,v8m=it.v8mEvidence and {verdict=it.v8mRegression and it.v8mRegression.verdict,compared=it.v8mEvidence.compared,advice=it.v8mEvidence.advice} or nil,note="Ket luan RUM theo tung co che; AI khong duoc de xuat cao hon verdict."}
end

-- gop kien thuc AI vao bao cao (ban sao). AI khong bao gio nang ket luan len cao hon bang chung RUM.
local function norm(s) return low(s):gsub("[^%w]","") end
function UF.merge(rep,ai)
    if type(rep)~="table" then return nil end
    local out={}
    for k,v in pairs(rep) do out[k]=v end
    local by={}
    for _,m in ipairs((type(ai)=="table" and ai.mechanisms) or {}) do by[norm(m.system)]=by[norm(m.system)] or m end
    local mm={}
    local matched=0
    for i,m in ipairs(rep.mechanisms or {}) do
        local c={}
        for k,v in pairs(m) do c[k]=v end
        local am=by[norm(m.system)]
        if am then
            matched=matched+1
            local conf=am.confidence
            local note
            if conf=="FACT" and m.verdict~="SUPPORTED" then conf="HYPOTHESIS";note="AI nêu FACT nhưng bằng chứng RUM chưa SUPPORTED: hạ xuống HYPOTHESIS." end
            c.ai={summary=am.summary,confidence=conf or "HYPOTHESIS",downgraded=note,evidenceRefs=am.evidenceRefs}
        end
        mm[i]=c
    end
    out.mechanisms=mm
    out.aiSync={mechanismsFromAI=type(ai)=="table" and #(ai.mechanisms or {}) or 0,matched=matched}
    if UF.lastGraph and RUM.Intel and RUM.Intel.graphAddAI then local okA,na=pcall(RUM.Intel.graphAddAI,UF.lastGraph,nil,mm) if okA then out.aiSync.graphAiClaims=na end end
    return out
end

-- dong bao cao cho nhom quan sat giao tiep runtime (chi hien khi co du lieu)
function UF.runtimeLines(it,L)
    if it.comm and it.comm.remotes>0 then
        L[#L+1]=("- Giao tiếp: %d remote có telemetry, %d có cờ chất lượng."):format(it.comm.remotes,it.comm.flaggedRemotes)
        for _,x in ipairs(it.comm.items or {}) do
            if #x.flags>0 then L[#L+1]=("  · %s: %s (gọi %d, lỗi %s%%)"):format(lastSeg(x.remote),table.concat(x.flags,","),x.calls,tostring(math.floor((x.failureRate or 0)*100))) end
        end
    end
    if it.runtime then
        local rt=it.runtime
        if rt.latency then L[#L+1]=("- Độ trễ phản hồi: trung vị %ss, p90 %ss (n=%d)."):format(tostring(rt.latency.median),tostring(rt.latency.p90),rt.samples) end
        for _,n in ipairs(rt.notes or {}) do L[#L+1]="- "..n end
    end
    if it.timeline and it.timeline.events>0 then
        local t=it.timeline
        L[#L+1]=("- Dòng thời gian: %d sự kiện trong %ss; chuỗi lặp: %s."):format(t.events,tostring(t.durationSeconds),(#t.frequentSequences>0) and (t.frequentSequences[1].sequence.." ×"..t.frequentSequences[1].count) or "không có")
    end
    if it.correlate and #it.correlate.links>0 then
        local k=it.correlate.links[1]
        L[#L+1]=("- Liên kết mạnh nhất: %s → %s (%d/%d lần, giả thuyết)."):format(lastSeg(k.remote),tostring(k.key),k.hits,k.calls)
    end
    if it.errors and it.errors.failureNotices>0 then
        local c={}
        for k,v in pairs(it.errors.byClass) do c[#c+1]=k.."×"..v end
        table.sort(c)
        L[#L+1]="- Thông báo lỗi theo loại (từ khóa): "..table.concat(c,", ")
    end
    if it.changes then
        local c=it.changes
        if c.status=="OBSERVED_DIFF" then L[#L+1]=("- So với phiên %s: +%d / -%d / đổi %d đối tượng%s."):format(tostring(c.previousSession),c.added,c.removed,c.changed,c.versionChanged and " (khác phiên bản place)" or "")
        elseif c.status=="BASELINE" then L[#L+1]="- Theo dõi thay đổi: đã lưu mốc phiên này, chưa có phiên trước để so." end
    end
    if it.periodic then
        for i,x in ipairs(it.periodic.periodicKeys or {}) do if i<=3 then L[#L+1]=("- Chu kỳ: khóa %s đổi mỗi %ss (%d lần, %s%% không do lần gọi nào)."):format(tostring(x.key),tostring(x.periodSeconds),x.events,tostring(math.floor(x.unattributedShare*100))) end end
        for i,x in ipairs(it.periodic.timeGated or {}) do if i<=3 then L[#L+1]=("- Phụ thuộc thời gian: %s %s (khóa %s, giả thuyết)."):format(lastSeg(x.remote),x.pattern,tostring(x.key)) end end
        for i,x in ipairs(it.periodic.hitRateShift or {}) do if i<=2 then L[#L+1]=("- Tỷ lệ thành công của %s đổi theo thời gian: %s → %s."):format(lastSeg(x.remote),tostring(x.firstHalf),tostring(x.secondHalf)) end end
    end
    if it.references then
        local c=it.references.counts or {}
        L[#L+1]=("- Tham chiếu: %d ObjectValue (%d treo), %d script→remote, %d require."):format(c.object_ref or 0,it.references.danglingObjectRefs or 0,c.script_remote or 0,c.script_require or 0)
    end
    if it.changes and it.changes.status=="OBSERVED_DIFF" and #(it.changes.byProperty or {})>0 then
        local p={}
        for _,x in ipairs(it.changes.byProperty) do if #p<4 then p[#p+1]=x.property.."×"..x.count end end
        L[#L+1]="  · Thuộc tính đổi nhiều nhất: "..table.concat(p,", ")
    end
    if it.integrity and it.integrity.score then L[#L+1]=("- Toàn vẹn dữ liệu: %s (%d điểm bất nhất quán / %d lần gọi); chất lượng tổng hợp %s."):format(tostring(it.integrity.score),it.integrity.issueCount,it.integrity.checked,it.dataQuality and it.dataQuality.level or "?") end
    if it.explorer and it.explorer.objects>0 then L[#L+1]=("- Explorer: %d đối tượng, sâu tối đa %d, lớp nhiều nhất %s."):format(it.explorer.objects,it.explorer.maxDepth,it.explorer.topClasses[1] and it.explorer.topClasses[1].class or "?") end
    if it.perf then L[#L+1]=("- Hiệu năng phân tích: %ss, %s KB bộ nhớ Lua tăng, %d lần gọi."):format(tostring(it.perf.seconds),tostring(it.perf.memKB),it.perf.calls or 0) end
    if it.coverage and it.coverage.completeness then
        L[#L+1]=("- Độ phủ dữ liệu: %s%% (%s) trên phần client quan sát được."):format(tostring(math.floor(it.coverage.completeness*100)),it.coverage.level)
        for i,g in ipairs(it.coverage.gaps or {}) do if i<=3 then L[#L+1]="  · Thiếu: "..g.detail end end
    end
    if it.protocol and it.protocol.status=="OBSERVED_DIFF" then
        local p=it.protocol
        if p.changeTotal>0 or #p.newRemotes>0 then
            L[#L+1]=("- Tiến hóa giao thức vs phiên %s: %d thay đổi, %d remote mới%s."):format(tostring(p.previousSession),p.changeTotal,#p.newRemotes,p.versionChanged and " (khác phiên bản game)" or "")
            for i,c in ipairs(p.changes or {}) do if i<=3 then L[#L+1]=("  · %s.%s: %s → %s"):format(lastSeg(c.remote),c.field,tostring(c.before),tostring(c.after)) end end
        end
    end
    if it.causal then
        for i,x in ipairs(it.causal.results or {}) do
            if i<=3 and x.verdict~="insufficient_controls" then L[#L+1]=("- Đối chứng: %s → %s: %s (xuất hiện %s%% sau hành động, nền %s%%, p=%s)."):format(lastSeg(x.remote),tostring(x.key),x.verdict,tostring(math.floor(x.hitRate*100)),x.controlRate and tostring(math.floor(x.controlRate*100)) or "?",tostring(x.permutationP)) end
        end
    end
    if it.replay and it.replay.status=="BEHAVIOR_CHANGED" then
        for i,c in ipairs(it.replay.changes or {}) do if i<=3 then L[#L+1]=("- Phân tích lại cùng dữ liệu: %s đổi (+%d / -%d)%s."):format(c.analyzer,c.addedTotal,c.removedTotal,c.versionChanged and (" · "..tostring(c.versionBefore).."→"..tostring(c.versionAfter)) or "") end end
    end
    if it.reliability and it.reliability.status=="OBSERVED_DATA_CHECK" then
        local r=it.reliability
        L[#L+1]=("- Độ tin cậy dữ liệu: %s (%s) · %d đáng tin / %d có điều kiện / %d không đáng tin; %s%% thay đổi state ngoài cửa sổ mọi lần gọi."):format(tostring(r.score),r.level,r.grades.reliable,r.grades.qualified,r.grades.unreliable,tostring(math.floor(((r.missedStateChanges and r.missedStateChanges.share) or 0)*100)))
        for i,a in ipairs(r.actions or {}) do if i<=2 then L[#L+1]="  · "..a.detail end end
    end
    if it.evidenceGraph and #(it.evidenceGraph.chains or {})>0 then
        L[#L+1]=("- Đồ thị bằng chứng: %d nút, %d cạnh; chuỗi mạnh nhất: %s → %s → %s (%d/%d lần gọi, %s)."):format(it.evidenceGraph.nodes,it.evidenceGraph.edges,it.evidenceGraph.chains[1].remote,it.evidenceGraph.chains[1].key,it.evidenceGraph.chains[1].system,it.evidenceGraph.chains[1].hits,it.evidenceGraph.chains[1].of or 0,tostring(it.evidenceGraph.chains[1].confidence))
    end
    if it.capture and it.capture.status=="OBSERVED_CAPTURE" then
        local c=it.capture
        L[#L+1]=("- Thu thập Remote: độ tin cậy %s, %s; hook thấy %d lần gọi, ghi %d, lỗi %d, ghi đĩa %d; executor %s."):format(c.level,c.lossless and "ĐÃ XÁC MINH ĐỦ (đọc lại tệp, số lượng/thứ tự khớp)" or ("CHƯA XÁC MINH"..(c.verification and (" ["..tostring(c.verification.status).."]") or "")..": không được xem là đủ dữ liệu"),c.flow.hookSeen,c.flow.recorded,c.flow.errors,c.flow.writtenToDisk or 0,c.compat and c.compat.grade or "?")
        for i,x in ipairs(c.issues or {}) do if i<=2 then L[#L+1]="  · "..x.detail end end
    end
    if it.disk then
        L[#L+1]=("- Đĩa→phân tích: %d lần gọi chỉ có trên đĩa được đưa vào phân tích (khớp RAM %d, trùng loại %d, sai thứ tự %d); chúng chưa có kết quả đo state."):format(it.disk.diskOnly or 0,it.disk.matched or 0,it.disk.dupDropped or 0,it.disk.orderViolations or 0)
    end
    if it.schemaEvolution and (it.schemaEvolution.changeTotal or 0)>0 then
        L[#L+1]=("- Cấu trúc tham số Remote đổi so với phiên trước: %d thay đổi."):format(it.schemaEvolution.changeTotal)
        for i,e in ipairs(it.schemaEvolution.changes or {}) do if i<=3 then L[#L+1]=("  · %s %s: %s"):format(lastSeg(e.remote),tostring(e.path),e.change) end end
    end
    if it.smart and it.smart.status=="OBSERVED_LINKS" then
        for i,l in ipairs(it.smart.links or {}) do if i<=3 then L[#L+1]=("- Liên kết Remote→State: %s → %s, độ tin cậy %s (%s)%s."):format(lastSeg(l.remote),l.key,l.level,tostring(l.score),#l.downgrades>0 and (", hạ bậc: "..table.concat(l.downgrades,",")) or "") end end
    end
    for i,x in ipairs(it.advisor and it.advisor.suggestions or {}) do if i<=3 then L[#L+1]=("- Nên kiểm thử thêm (%s): %s"):format(tostring(x.target),x.scenario) end end
    if it.remoteTimeline and it.remoteTimeline.total>0 then
        local t=it.remoteTimeline
        L[#L+1]=("- Dòng thời gian Remote→State→kết quả: %d lần gọi, %d có đổi state, %d có kết quả gameplay, %d đổi state mồ côi."):format(t.calls,t.withStateChange,t.withGameplayResult,t.orphanStateEvents)
    end
    if it.attribution and it.attribution.status=="OBSERVED_ATTRIBUTION" and #(it.attribution.edges or {})>0 then
        local a=it.attribution
        L[#L+1]=("- Remote→State theo sự kiện: %d sự kiện state, %s%% độc quyền một remote, %d mơ hồ, %d không thuộc lần gọi nào."):format(a.events,tostring(math.floor(a.exclusiveShare*100)),a.ambiguous,a.unattributed)
        for i,e in ipairs(a.edges) do if i<=2 then L[#L+1]=("  · %s → %s: %d độc quyền (%d có diff khớp), trễ %ss, %s."):format(lastSeg(e.remote),e.key,e.exclusive,e.confirmed,e.lag and tostring(e.lag.median) or "?",e.delta and e.delta.direction or "?") end end
    end
    if it.sequences and it.sequences.status=="OBSERVED_SEQUENCES" then
        for i,f in ipairs(it.sequences.frequent or {}) do if i<=2 then L[#L+1]=("- Chuỗi hành động: %s ×%d (xác suất %s%s)."):format(f.sequence,f.count,tostring(f.probability),f.regular and ", nhịp đều" or "") end end
        for i,p in ipairs(it.sequences.preconditions or {}) do if i<=2 then L[#L+1]="- Tiền quyết (giả thuyết): "..p.pattern end end
    end
    for i,r in ipairs(it.behavior and it.behavior.rules or {}) do
        if i<=3 then L[#L+1]=("- Quy luật %s: %s — %s (chính xác %s vs nền %s, p=%s, kiểm chứng: %s)."):format(lastSeg(r.remote),r.kind,r.cond,tostring(r.accuracy),tostring(r.baseline),tostring(r.p or "-"),tostring(r.validation or "chưa")) end
    end
    if it.validation and it.validation.status=="OBSERVED_VALIDATION" then
        L[#L+1]=("- Kiểm chứng chia đôi thời gian: %s — %d/%d quy tắc tái lập ở cả hai nửa, %d không tái lập."):format(it.validation.verdict,it.validation.reproduced,it.validation.rules,it.validation.notReproduced)
    end
    if it.traces then
        local n=0 for _ in pairs(it.traces.mechanisms or {}) do n=n+1 end
        L[#L+1]=("- Truy vết: %d cơ chế và %d bất thường có liên kết tới call/state gốc (phiên %s)."):format(n,#(it.traces.anomalies or {}),tostring(it.traces.sessionId))
    end
    if it.perf and it.perf.snapshots then L[#L+1]=("- Đọc state khi quan sát: %d lần đọc thật, %d lần dùng chung."):format(it.perf.snapshots.taken or 0,it.perf.snapshots.shared or 0) end
end

function UF.toMarkdown(rep,ai)
    local r=UF.merge(rep,ai)
    if not r then return "# Chua co bao cao thong nhat\n" end
    local L={}
    L[#L+1]="# RUM — BÁO CÁO THỐNG NHẤT THEO CƠ CHẾ GAMEPLAY"
    local c=r.summary.counts
    L[#L+1]=("%d cơ chế: SUPPORTED %d · PARTIAL %d · INSUFFICIENT %d · tham chiếu kiểm chứng %d/%d"):format(r.basis.mechanisms,c.SUPPORTED,c.PARTIAL,c.INSUFFICIENT,r.basis.refsVerified,r.basis.refsChecked)
    L[#L+1]=""
    for _,x in ipairs(r.rules) do L[#L+1]="- "..x end
    for _,m in ipairs(r.mechanisms) do
        L[#L+1]=""
        L[#L+1]=("## %s [%s] — %s%s"):format(tostring(m.system),tostring(m.group),m.verdict,m.confidence and (" · tin cậy "..m.confidence.grade..m.confidence.score) or "")
        local st={}
        for _,s in ipairs(UF.STAGES) do st[#st+1]=s..":"..tostring(m.stages[s]) end
        L[#L+1]="Giai đoạn: "..table.concat(st,", ").." (đủ "..math.floor(m.completeness*100).."%)"
        if #m.remotes>0 then
            local rn={}
            for _,p in ipairs(m.remotes) do rn[#rn+1]=lastSeg(p) end
            L[#L+1]="Remote: "..table.concat(rn,", ")
        end
        if #m.stateKeys>0 then L[#L+1]="Khóa state liên quan: "..table.concat(m.stateKeys,", ") end
        for _,k in ipairs(m.correlations) do
            L[#L+1]=("- [%s %s] %s %s → %s: %s/%s lần%s%s"):format(k.confidence and k.confidence.grade or "?",k.confidence and k.confidence.score or "?",lastSeg(k.remote),tostring(k.args),tostring(k.key),tostring(k.hits),tostring(k.calls),k.meanDelta and (" Δ"..tostring(k.meanDelta)) or "",k.ambient and " (NỀN)" or "")
        end
        for _,e in ipairs(m.economy) do L[#L+1]=("- Kinh tế %s: kiếm %s/ph, tiêu %s/ph"):format(tostring(e.key),tostring(e.earnPerMin),tostring(e.spendPerMin)) end
        for _,s in ipairs(m.stateMachines) do L[#L+1]="- Máy trạng thái "..tostring(s.key)..": "..table.concat(s.transitions,"; ") end
        for _,p in ipairs(m.progression) do L[#L+1]=("- Tiến trình %s (%s) tăng %s lần"):format(tostring(p.key),tostring(p.role),tostring(p.increases)) end
        for _,p in ipairs(m.rules) do L[#L+1]=("- Rule %s: %s"):format(tostring(p.id),tostring(p.verdict)) end
        for _,p in ipairs(m.loops) do L[#L+1]="- Vòng lặp: "..p.steps end
        for _,k in ipairs(m.contradictions) do L[#L+1]=("- MÂU THUẪN %s→%s: có %s / không %s%s"):format(lastSeg(k.remote),tostring(k.key),tostring(k.hits),tostring(k.misses),(k.hiddenCondition and k.hiddenCondition.candidates[1]) and (" · giả thuyết "..k.hiddenCondition.candidates[1].rule) or "") end
        for _,f in ipairs(m.logic and m.logic.formulas or {}) do
            local u=f.uncertainty or {}
            local unc=(u.completeness and (" · bằng chứng "..(u.completeness=="adequate" and "đủ" or "CHƯA ĐỦ")) or "")..(u.slopeCI and (" · CI95% hệ số ["..tostring(u.slopeCI[1])..","..tostring(u.slopeCI[2]).."]") or "")
            if f.kind=="constant" then L[#L+1]=("- Công thức (giả thuyết) %s: %s thay đổi %s mỗi lần%s"):format(lastSeg(f.remote),tostring(f.key),tostring(f.value),unc)
            elseif f.model=="quadratic" and f.coef then L[#L+1]=("- Công thức (giả thuyết, bậc hai) %s: Δ%s = %s×%s² + %s×%s + %s (n=%s)%s"):format(lastSeg(f.remote),tostring(f.key),tostring(f.coef.a),tostring(f.from),tostring(f.coef.b),tostring(f.from),tostring(f.coef.c),tostring(f.n),unc)
            elseif f.model=="tier" and f.levels then
                local parts={}
                for _,lv in ipairs(f.levels) do parts[#parts+1]=tostring(lv.x).."→"..tostring(lv.delta) end
                L[#L+1]=("- Công thức (giả thuyết, bậc thang) %s: Δ%s theo %s: %s%s"):format(lastSeg(f.remote),tostring(f.key),tostring(f.from),table.concat(parts,"; "),unc)
            else L[#L+1]=("- Công thức (giả thuyết, %s) %s: Δ%s = %s×%s + %s (R²=%s, n=%s)%s"):format(tostring(f.model or "linear"),lastSeg(f.remote),tostring(f.key),tostring(f.slope),tostring(f.from),tostring(f.intercept),tostring(f.r2),tostring(f.n),unc) end
        end
        for _,f in ipairs(m.logic and m.logic.cooldowns or {}) do L[#L+1]=("- Thời gian hồi (giả thuyết) %s: > %ss, ≤ %ss kể từ lần thành công trước"):format(lastSeg(f.remote),tostring(f.lowerBound),tostring(f.afterSeconds)) end
        for _,c in ipairs(m.conflicts or {}) do L[#L+1]="- XUNG ĐỘT "..c.code..": "..c.detail end
        if m.uncertainty then L[#L+1]=("- Độ tin cậy kết luận: %s (bằng chứng %s; mẫu tương quan tối thiểu %s; %d mục logic chưa đủ bằng chứng)"):format(m.uncertainty.reliability,tostring(m.uncertainty.evidenceLevel),tostring(m.uncertainty.minCorrelationSamples),m.uncertainty.limitedLogic or 0) end
        if m.evidenceIntel then L[#L+1]=("- Bằng chứng: %s (%d nguồn độc lập)%s"):format(m.evidenceIntel.level,m.evidenceIntel.independentSources,#m.evidenceIntel.disagreements>0 and (" · BẤT ĐỒNG: "..table.concat(m.evidenceIntel.disagreements," | ")) or "") end
        for _,a in ipairs(m.anomalies or {}) do L[#L+1]=("- BẤT THƯỜNG [%s] %s: %s"):format(a.severity,a.type,a.detail) end
        for _,rc in ipairs(m.rootCauses or {}) do
            L[#L+1]="- Nguyên nhân gốc cho "..rc.problem..":"
            for _,c in ipairs(rc.candidates) do L[#L+1]=("    · [%s] %s — %s → kiểm chứng: %s"):format(c.likelihood,c.cause,tostring(c.evidence),tostring(c.verifyBy)) end
        end
        local ev=m.history and m.history.evolution
        if ev and (ev.status=="evolved" or ev.status=="changed_within_version") then
            L[#L+1]=("- TIẾN HÓA: %s%s"):format(ev.status,ev.previousVersion and (" (so với phiên bản "..tostring(ev.previousVersion)..")") or "")
        end
        if m.history and (m.history.sessions or 0)>1 then
            L[#L+1]=("- Tích lũy: %d phiên (phiên bản %s) · %d giai đoạn đã quan sát · kết luận tích lũy %s%s"):format(m.history.sessions,tostring(m.history.placeVersion),m.history.stagesAccumulated,tostring(m.verdictAccumulated),(m.history.newStages and #m.history.newStages>0) and (" · mới: "..table.concat(m.history.newStages,",")) or "")
            for _,ch in ipairs(m.history.changes or {}) do L[#L+1]="  ⚠ "..ch end
        end
        if m.ai then
            L[#L+1]=("- AI [%s]: %s%s"):format(tostring(m.ai.confidence),tostring(m.ai.summary),m.ai.downgraded and (" ⚠ "..m.ai.downgraded) or "")
        end
        for _,g in ipairs(m.gaps) do L[#L+1]=("- THIẾU %s: %s"):format(g.code,g.detail) end
        for _,q in ipairs(m.requests) do L[#L+1]="  → "..q.instruction end
    end
    local it=r.intel
    if it then
        L[#L+1]=""
        L[#L+1]="## Phân tích liên hệ thống & bất thường"
        if it.plan then L[#L+1]=("Hồ sơ phân tích thích nghi: thể loại gợi ý %s (chưa hiệu chuẩn); ưu tiên: %s"):format(tostring(it.plan.genre),table.concat(it.plan.emphasis or {},", ")) end
        if it.cross then
            for _,e in ipairs(it.cross.edges or {}) do L[#L+1]=("- %s → %s qua %s (%s, %s)"):format(tostring(e.from),tostring(e.to),tostring(e.via),e.kind,e.strength) end
            for _,x in ipairs(it.cross.cycles or {}) do L[#L+1]=("- Phụ thuộc vòng: %s ↔ %s"):format(tostring(x.a),tostring(x.b)) end
            for _,x in ipairs(it.cross.propagationRisks or {}) do L[#L+1]="- Rủi ro lan truyền: "..x.detail end
        end
        local lg=it.logic
        if lg and lg.status=="analyzed" then
            for _,b in ipairs(lg.rootBlockers or {}) do L[#L+1]=("- Rule gốc chặn %d rule khác: %s (%s)"):format(#b.blocks,b.rule,b.verdict) end
            for _,x in ipairs(lg.conflicts or {}) do L[#L+1]="- Xung đột rule: "..x.detail end
            for _,x in ipairs(lg.unreachable or {}) do L[#L+1]=("- Rule %s: %s"):format(x.rule,x.reason) end
            for _,x in ipairs(lg.exceptions or {}) do L[#L+1]=("- Ngoại lệ rule %s: %s"):format(x.rule,x.detail) end
            local cv=lg.coverage or {}
            if cv.remotesNotInGame and #cv.remotesNotInGame>0 then L[#L+1]="- Đặc tả khai báo remote không có trong game: "..table.concat(cv.remotesNotInGame,", ") end
            if cv.undeclaredRemotes and #cv.undeclaredRemotes>0 then L[#L+1]="- Remote có trong game nhưng chưa khai báo trong đặc tả: "..table.concat(cv.undeclaredRemotes,", ") end
        elseif lg then L[#L+1]="- Logic Intelligence: không có đặc tả được cấp quyền nên bỏ qua." end
        if it.v8mRegression then
            local v=it.v8mRegression
            L[#L+1]=("- So sánh V8M từng lần quét ↔ Master: %s (%d↔%d cơ chế, mất %d, trường kém hơn %d, trường tốt hơn %d)"):format(tostring(v.verdict),v.perScanItems,v.masterItems,v.lostCount or 0,v.regressedCount,v.improvedFields)
            if it.v8mEvidence then L[#L+1]="  "..it.v8mEvidence.advice end
        end
        local ev=it.evolution
        if ev then
            if #(ev.evolved or {})>0 then L[#L+1]="- Cơ chế đã thay đổi so với phiên bản trước: "..table.concat((function() local n={} for i,x in ipairs(ev.evolved) do n[i]=tostring(x.system) end return n end)(),", ") end
            if #(ev.removed or {})>0 then L[#L+1]="- Cơ chế biến mất: "..table.concat(ev.removed,", ") end
            if #(ev.changedWithinVersion or {})>0 then L[#L+1]="- Cơ chế đổi ngay trong phiên bản (kiến thức cũ đã bỏ): "..table.concat(ev.changedWithinVersion,", ") end
        end
        UF.runtimeLines(it,L)
        for _,a in ipairs(r.unassigned.anomalies or {}) do L[#L+1]=("- Bất thường chưa gán cơ chế: %s %s"):format(a.type,tostring(a.remote or a.key)) end
    end
    if #r.unassigned.remotes>0 then
        L[#L+1]=""
        L[#L+1]="## Chưa gán cơ chế"
        L[#L+1]="Remote có tương quan nhưng không thuộc cơ chế nào đã nhận diện: "..table.concat(r.unassigned.remotes,", ")
    end
    L[#L+1]=""
    return table.concat(L,"\n")
end

-- ---------- kiem thu hoi quy voi du lieu co dinh ----------
local function fixture()
    local function F(v,s) return {value=v,status=s} end
    local items={
        {system="Shop",group="Economy",status="Detected",readiness="B",score=30,fields={
            Action=F({{path="Game.Remotes.Buy"}},"Observed"),Input=F({"x"},"Observed"),Result=F({state_changed=5},"Observed"),StateAfter=F({"Coins"},"Observed"),
            Failure=F(nil,"Missing"),Cost=F(nil,"Missing"),Reward=F(nil,"Missing"),Duration=F(nil,"Missing"),
            Evidence=F({records=3,observedRemotes=5,outcomesChanged=5,stateKeysLinked={"Coins"}},"Observed")}},
        {system="Quest",group="Progress",status="Weak",readiness="D",score=5,fields={
            Action=F(nil,"Missing"),Result=F(nil,"Missing"),StateAfter=F(nil,"Missing"),Evidence=F({records=1,stateKeysLinked={"QuestStep"}},"Observed")}},
    }
    local deep={correlations={
        {remote="Game.Remotes.Buy",args="(#)",key="Coins",calls=8,hits=8,confidence={grade="A",score=90},meanDelta=-50},
        {remote="Game.Remotes.Mystery",args="()",key="Gems",calls=4,hits=4,confidence={grade="B",score=60}},
        {remote="Game.Remotes.Buy",args="(#)",key="Tick",calls=8,hits=8,confidence={grade="C",score=20},ambient=true}},
        contradictions={},basis={calls=12},coverage={uncalled={"QuestStart"},singleVariant={}}}
    local remotes={a={path="Game.Remotes.Buy",inventory=true,outgoing=8},b={path="Game.Remotes.Mystery",inventory=true,outgoing=4}}
    return {items=items,a={basis={}},deep=deep,remotes=remotes,ST={keys={Coins={}}}}
end
RUM.Tests.add("unify: bao cao theo co che — ket luan, kiem chung tham chieu, khoang trong, remote chua gan",function()
    local r=UF.build(fixture())
    local shop,quest
    for _,m in ipairs(r.mechanisms) do if m.system=="Shop" then shop=m elseif m.system=="Quest" then quest=m end end
    if not shop or not quest then return false,"thieu co che" end
    if shop.verdict~="SUPPORTED" then return false,"Shop="..tostring(shop.verdict) end
    if quest.verdict~="INSUFFICIENT" then return false,"Quest="..tostring(quest.verdict) end
    local gaps={}
    for _,g in ipairs(quest.gaps) do gaps[g.code]=true end
    if not gaps["stage_missing:Action"] then return false,"khong phat hien thieu Action" end
    local badKey=false
    for _,p in ipairs(quest.verification.problems) do if p=="state_key_not_captured:QuestStep" then badKey=true end end
    if not badKey then return false,"khong kiem chung khoa state" end
    if #shop.correlations~=2 then return false,"tuong quan gan sai: "..#shop.correlations end
    if r.unassigned.remotes[1]~="Mystery" then return false,"remote chua gan" end
    return (r.summary.counts.SUPPORTED==1 and r.summary.counts.INSUFFICIENT==1 and r.basis.refsChecked==3 and r.basis.refsVerified==2) or false,"dem"
end)
RUM.Tests.add("unify: dieu kien ung ho bi chan khi co mau thuan hoac tham chieu hong",function()
    local f=fixture()
    f.deep.contradictions={{remote="Game.Remotes.Buy",key="Coins",hits=4,misses=3}}
    local r=UF.build(f)
    for _,m in ipairs(r.mechanisms) do if m.system=="Shop" then return m.verdict=="PARTIAL" or false,"Shop="..tostring(m.verdict) end end
    return false,"thieu Shop"
end)
RUM.Tests.add("unify: ban gon cho Analyst khong mat verdict/khoang trong",function()
    local c=UF.compact(UF.build(fixture()))
    local sh
    for _,m in ipairs(c.mechanisms) do if m.system=="Shop" then sh=m end end
    return (sh and sh.verdict=="SUPPORTED" and sh.grade=="A" and sh.remotes[1]=="Buy" and c.mechanisms[2].gaps[1]~=nil) or false,"compact"
end)
RUM.Tests.add("unify: yeu cau playtest dung chung khoa voi V10 (khong trung)",function()
    local r=UF.build(fixture())
    for _,m in ipairs(r.mechanisms) do
        if m.system=="Quest" then
            for _,q in ipairs(m.requests) do if q.field=="Action" and q.instruction==UF.STAGE_REQ.Action[1] then return true end end
        end
    end
    return false,"khong co yeu cau Action"
end)
RUM.Tests.add("unify: AI khong nang ket luan (FACT bi ha khi chua SUPPORTED) + markdown",function()
    local r=UF.build(fixture())
    local merged=UF.merge(r,{mechanisms={{system="Quest",summary="Nhiem vu",confidence="FACT"},{system="Shop",summary="Mua do",confidence="FACT"}}})
    local q,s
    for _,m in ipairs(merged.mechanisms) do if m.system=="Quest" then q=m elseif m.system=="Shop" then s=m end end
    if not (q.ai and q.ai.confidence=="HYPOTHESIS" and q.ai.downgraded) then return false,"khong ha FACT" end
    if not (s.ai and s.ai.confidence=="FACT") then return false,"Shop SUPPORTED phai giu FACT" end
    local md=UF.toMarkdown(r,{mechanisms={}})
    return (md:find("## Shop",1,true) and md:find("THIẾU stage_missing:Action",1,true) and merged.aiSync.matched==2) or false,"markdown/aiSync"
end)
RUM.State.register("unify",{version=1,
    save=function() return UF.ledger end,
    load=function(d) if type(d)=="table" and type(d.mech)=="table" and type(d.order)=="table" then UF.ledger=d end end})
RUM.Tests.add("unify: so tich luy — khong xin lai giai doan da quan sat, ket luan tich luy, idempotent theo phien",function()
    local L={schema=1,mech={},order={}}
    local f=fixture()
    f.ledger=L;f.sessionId="S1";f.placeVersion=7
    UF.build(f)
    -- phien 2: Quest tu Missing -> cung phien ban; gia lap Shop mat Result
    local f2=fixture()
    f2.items[1].fields.Failure={value={1},status="Observed"}
    f2.ledger=L;f2.sessionId="S2";f2.placeVersion=7
    UF.build(f2)
    -- phien 3: Failure khong con quan sat => khong bi xin lai, carried
    local f3=fixture()
    f3.ledger=L;f3.sessionId="S3";f3.placeVersion=7
    local r3=UF.build(f3)
    local shop
    for _,m in ipairs(r3.mechanisms) do if m.system=="Shop" then shop=m end end
    local carried=false
    for _,c in ipairs(shop.carried) do if c=="Failure" then carried=true end end
    if not carried then return false,"Failure phai la carried" end
    for _,g in ipairs(shop.gaps) do if g.code=="stage_missing:Failure" then return false,"van xin lai Failure" end end
    if shop.history.sessions~=3 then return false,"sessions="..tostring(shop.history.sessions) end
    UF.build(f3)  -- chay lai cung phien: khong cong don
    local e=L.mech.Shop.versions["7"]
    return (e and e.sessions==3) or false,"idempotent"
end)
RUM.Tests.add("unify: phien ban khac => khong mang giai doan cu; gioi han so co che",function()
    local L={schema=1,mech={},order={}}
    local f=fixture();f.ledger=L;f.sessionId="S1";f.placeVersion=1
    f.items[1].fields.Failure={value={1},status="Observed"}
    UF.build(f)
    local g=fixture();g.ledger=L;g.sessionId="S2";g.placeVersion=2
    local r=UF.build(g)
    local shop
    for _,m in ipairs(r.mechanisms) do if m.system=="Shop" then shop=m end end
    if #shop.carried~=0 then return false,"khong duoc mang giua phien ban" end
    for i=1,100 do
        local h=fixture();h.items={{system="M"..i,group="x",fields={Action={value={{path="A.R"..i}},status="Observed"}}}};h.ledger=L;h.sessionId="S9";h.placeVersion=2
        UF.build(h)
    end
    return (#L.order<=80) or false,"cap="..#L.order
end)
RUM.Tests.add("unify: xung dot cheo ha SUPPORTED (cong thuc giam khoa khong co chi tieu; cong thuc khong on dinh)",function()
    local f=fixture()
    f.deep.formulas={{remote="Game.Remotes.Buy",key="Coins",kind="constant",value=-5}}
    f.a.economy={resources={{key="Coins",faucets={},sinks={},ratesPerMinute={earn=3,spend=0}}}}
    local r=UF.build(f)
    local shop
    for _,m in ipairs(r.mechanisms) do if m.system=="Shop" then shop=m end end
    if shop.verdict~="PARTIAL" then return false,"verdict="..tostring(shop.verdict) end
    local ok=false
    for _,c in ipairs(shop.conflicts) do if c.code=="formula_without_sink" then ok=true end end
    if not ok then return false,"thieu xung dot" end
    local g=fixture()
    g.deep.formulas={{remote="Game.Remotes.Buy",key="Coins",kind="constant",value=-5}}
    g.deep.contradictions={{remote="Game.Remotes.Buy",key="Coins",hits=4,misses=3}}
    local r2=UF.build(g)
    for _,m in ipairs(r2.mechanisms) do if m.system=="Shop" then
        for _,c in ipairs(m.conflicts) do if c.code=="formula_unstable" then return true end end
    end end
    return false,"thieu formula_unstable"
end)
RUM.Tests.add("unify+intel: bat thuong nghiem trong ha SUPPORTED; bat dong dac ta ha SUPPORTED; ho so thich nghi doi thu tu yeu cau",function()
    local f=fixture()
    f.intel={anomalies={{type="negative_balance",severity="high",remote="Game.Remotes.Buy",key="Coins",detail="Coins am"}},
        plan={priorityStages={"Duration"}}}
    local r=UF.build(f)
    local shop
    for _,m in ipairs(r.mechanisms) do if m.system=="Shop" then shop=m end end
    if shop.verdict~="PARTIAL" then return false,"anomaly: "..tostring(shop.verdict) end
    if not shop.rootCauses or #shop.rootCauses<1 then return false,"thieu nguyen nhan goc" end
    if shop.requests[1].field~="Duration" then return false,"uu tien yeu cau: "..tostring(shop.requests[1].field) end
    local g=fixture()
    g.spec={systems={{id="Shop",remotes={"SomethingElse"}}}}
    local r2=UF.build(g)
    for _,m in ipairs(r2.mechanisms) do if m.system=="Shop" then
        local ok=false
        for _,c in ipairs(m.conflicts) do if c.code=="source_disagreement" then ok=true end end
        return (ok and m.verdict=="PARTIAL") or false,"dac ta bat dong"
    end end
    return false,"thieu Shop"
end)
RUM.Tests.add("unify+evolution: phien ban moi => co che 'evolved'; doi trong cung phien ban => bo kien thuc cu",function()
    local L={schema=1,mech={},order={}}
    local f=fixture();f.ledger=L;f.sessionId="S1";f.placeVersion=1
    f.items[1].fields.Failure={value={1},status="Observed"}
    UF.build(f)
    local g=fixture();g.ledger=L;g.sessionId="S2";g.placeVersion=2
    g.items[1].fields.Action={value={{path="Game.Remotes.Buy"},{path="Game.Remotes.Sell"}},status="Observed"}
    local r=UF.build(g)
    local ev=r.intel.evolution
    if ev.previousVersion~="1" or #ev.evolved~=1 or ev.evolved[1].remotesAdded[1]~="Sell" then return false,"evolved" end
    -- cung phien ban 2: remote lai doi => changed_within_version, giai doan cu khong duoc mang
    local h=fixture();h.ledger=L;h.sessionId="S3";h.placeVersion=2
    h.items[1].fields.Action={value={{path="Game.Remotes.Buy"},{path="Game.Remotes.Sell2"}},status="Observed"}
    local r3=UF.build(h)
    if #r3.intel.evolution.changedWithinVersion~=1 then return false,"changed_within_version" end
    local shop
    for _,m in ipairs(r3.mechanisms) do if m.system=="Shop" then shop=m end end
    if #shop.carried~=0 then return false,"khong duoc mang kien thuc cu" end
    local md=UF.toMarkdown(r3,{mechanisms={}})
    return (md:find("Phân tích liên hệ thống",1,true)~=nil and md:find("đổi ngay trong phiên bản",1,true)~=nil),"markdown"
end)
RUM.Tests.add("unify+intel: ban gon cho Analyst co logic/bat thuong/cross/tien hoa",function()
    local f=fixture()
    f.intel={plan=RUM.Intel.plan({result="Tycoon"},{validCalls=9,mechanisms=2}),anomalies={{type="no_effect_remote",severity="low",remote="Game.Remotes.Mystery",detail="x"}},
        logic={status="analyzed",counts={PASS=1},rootBlockers={},conflicts={},unreachable={},exceptions={},coverage={}}}
    local c=UF.compact(UF.build(f))
    return (c.plan and c.plan.genre=="Tycoon" and c.anomalies[1] and c.logic and c.logic.counts.PASS==1 and c.evolution~=nil and c.mechanisms[1].evidence~=nil) or false,"compact"
end)
RUM.Tests.add("unify+uncertainty: do tin cay tong hop, CI/bang chung chua du hien thi, hoi quy V8M co trong bao cao",function()
    local f=fixture()
    f.deep.formulas={{remote="Game.Remotes.Buy",key="Coins",kind="linear_arg",model="proportional",from="arg2",slope=-10,intercept=0,n=6,r2=1,
        uncertainty={completeness="limited",slopeCI={-11.5,-8.5},relWidth=0.3}}}
    local cmp=RUM.Intel.compareMechanisms({{system="Shop",fields={Action={status="Observed"}}}},{{system="Shop",fields={Action={status="Observed"}}}})
    local L={}
    f.intel={v8mRegression=cmp,v8mEvidence=RUM.Intel.v8mEvidence(L,"S1",cmp)}
    local r=UF.build(f)
    local shop
    for _,m in ipairs(r.mechanisms) do if m.system=="Shop" then shop=m end end
    if not shop.uncertainty or shop.uncertainty.reliability=="HIGH" or shop.uncertainty.limitedLogic~=1 then return false,"reliability" end
    local md=UF.toMarkdown(r,{mechanisms={}})
    return (md:find("CHƯA ĐỦ",1,true)~=nil and md:find("CI95%",1,true)~=nil and md:find("NO_LOSS_OBSERVED",1,true)~=nil),"markdown"
end)
RUM.Tests.add("unify+graph: do thi bang chung vao bao cao, ban gon cho AI, AI gan vao do thi, tin cay du lieu",function()
    local f=fixture()
    local calls={}
    for i=1,6 do calls[#calls+1]={callIndex=i,remote="Game.Remotes.Buy",observed=true,clock=i*3,outcome="state_changed",preState={Coins=100},stateDiff={Coins={before=100,after=90}},latency=0.2,window=2,settle=0.4} end
    f.calls=calls
    f.ST={log={{seq=1,c=3.2,k="Coins",from=100,to=90}},keys={}}
    f.intel={reliability=RUM.Intel.reliability(calls,f.ST,{window=2})}
    local r=UF.build(f)
    local eg=r.intel.evidenceGraph
    if not eg or #eg.chains<1 or eg.chains[1].key~="Coins" then return false,"do thi" end
    local c=UF.compact(r)
    if not c.reliability or not c.evidenceChains or c.evidenceChains[1].remote~="Buy" then return false,"ban gon" end
    local merged=UF.merge(r,{mechanisms={{system=r.mechanisms[1].system,summary="x",confidence="FACT"}}})
    if (merged.aiSync.graphAiClaims or 0)<1 then return false,"ai "..tostring(merged.aiSync.graphAiClaims) end
    local L={}
    UF.runtimeLines(r.intel,L)
    local joined=table.concat(L,"\n")
    return joined:find("Đồ thị bằng chứng",1,true)~=nil and joined:find("Độ tin cậy dữ liệu",1,true)~=nil,"dong bao cao"
end)
RUM.Tests.add("unify+behavior: quy luat/chuoi/quy cho su kien/kiem chung vao ban gon cho AI va dong bao cao",function()
    local f=fixture()
    f.intel={behavior={status="OBSERVED_BEHAVIOR",rules={{remote="Game.Remotes.Claim",kind="cooldown",cond="cách lần thành công trước ≥ 10s",accuracy=1,baseline=0.69,n=35,p=0.02,validation="reproduced"}}},
        sequences={status="OBSERVED_SEQUENCES",frequent={{sequence="A→B",count=4,probability=0.8,regular=true}},preconditions={{remote="G.B",requires="G.A",lift=0.9,pattern="B cần A",validation="partial"}}},
        attribution={status="OBSERVED_ATTRIBUTION",events=10,exclusive=8,ambiguous=1,unattributed=1,exclusiveShare=0.8,edges={{remote="G.Buy",key="Coins",exclusive=5,confirmed=5,ambiguous=0,strength="strong",lag={median=0.4},delta={direction="decrease"}}}},
        validation={status="OBSERVED_VALIDATION",verdict="VALIDATED",rules=3,reproduced=2,notReproduced=1,flagged={{analyzer="behavior",key="x"}}}}
    local r=UF.build(f)
    local c=UF.compact(r)
    if not c.behavior or c.behavior[1].validation~="reproduced" or c.behavior[1].remote~="Claim" then return false,"hanh vi" end
    if not c.sequences or c.sequences.preconditions[1].validation~="partial" or not c.attribution or c.attribution.edges[1].remote~="Buy" then return false,"chuoi/quy" end
    if not c.validation or c.validation.verdict~="VALIDATED" then return false,"kiem chung" end
    local L={}
    UF.runtimeLines(r.intel,L)
    local j=table.concat(L,"\n")
    return j:find("Quy luật Claim",1,true)~=nil and j:find("Kiểm chứng chia đôi",1,true)~=nil and j:find("Chuỗi hành động",1,true)~=nil,"dong bao cao"
end)
RUM.Tests.add("unify+capture: do tin cay thu thap, soi tham so, dong thoi gian vao bao cao va ban gon cho AI",function()
    local f=fixture()
    local calls={}
    for i=1,4 do calls[#calls+1]={callIndex=i,remote="Game.Remotes.Buy",observed=true,clock=i*5,outcome="state_changed",window=2,stateDiff={Coins={before=100,after=90}},args={argc=1,values={["1"]="x"}}} end
    f.calls=calls
    f.ST={log={{seq=1,c=5.2,k="Coins",from=100,to=90}},keys={}}
    local rep0={hook="hookmetamethod (x)",verify={status="VERIFIED"},capture={hookEntered=4,recorded=4,hookVerified=true},spill={enabled=true,written=4,pending=0},comm={rawCalls=4,rawCap=1200},modlog={},env={hookmetamethod=true,getnamecallmethod=true}}
    f.intel={capture=RUM.Intel.captureCoverage(rep0,calls),argSchema=RUM.Intel.argumentSchema(calls,nil)}
    local r=UF.build(f)
    if not r.intel.remoteTimeline or r.intel.remoteTimeline.calls~=4 then return false,"dong thoi gian" end
    local c=UF.compact(r)
    if not c.capture or c.capture.level~="HIGH" or c.capture.lossless~=true then return false,"ban gon" end
    local L={}
    UF.runtimeLines(r.intel,L)
    local j=table.concat(L,"\n")
    return j:find("Thu thập Remote",1,true)~=nil and j:find("Dòng thời gian Remote",1,true)~=nil,"dong bao cao"
end)
return UF
end)()














local V10
do
local okV10,resV10=pcall(function()
local M={}
M.VERSION="10.0"
local HttpService=game:GetService("HttpService")

-- ---------- tien ich ----------
local utc=RUM.Util.utc
local jenc=RUM.Util.jenc
local jdec=RUM.Util.jdec
local count=RUM.Util.count
local clip=RUM.Util.clip
M.log=function() end
local function say(level,msg) pcall(M.log,level,msg) end

local hash=RUM.Util.hash
M.hash=hash
local stable=RUM.Util.stable
M.stable=stable

-- ---------- luu tru ----------
local function canFS() return RUM.Storage.available() end
local function readText(name) return RUM.Storage.read(name) end
local function writeText(name,text,raw) return RUM.Storage.write(name,text,{raw=raw}) end
local function placeFile(kind) return "RUM_V10_"..kind.."_"..tostring(game.PlaceId)..".json" end

-- ---------- API key: luu file ngoai source, che truoc moi lan xuat ----------
M.PROVIDERS={"gemini","groq","openrouter"}
M.keys={gemini="",groq="",openrouter=""}
M.KEYFILE="RUM_V10_keys.json"
local function validProvider(p) for _,x in ipairs(M.PROVIDERS) do if x==p then return true end end return false end
local function redact(text)
    text=tostring(text)
    for _,k in pairs(M.keys) do
        if type(k)=="string" and #k>=8 then
            local esc=(k:gsub("%p","%%%0"))
            text=text:gsub(esc,"[REDACTED]")
        end
    end
    text=text:gsub("AIza[%w_%-]+","[REDACTED]")
    text=text:gsub("gsk_[%w]+","[REDACTED]")
    text=text:gsub("sk%-or%-v1%-[%w]+","[REDACTED]")
    text=text:gsub("AQ%.[%w_%-]+","[REDACTED]")
    return text
end
M.redact=redact
RUM.Storage.setRedactor(redact)   -- moi file ghi qua Storage deu bi che API key
say=function(level,msg) pcall(M.log,level,redact(msg)) end
function M.loadKeys()
    local raw=readText(M.KEYFILE)
    if not raw then return false end
    local d=jdec(raw)
    if type(d)~="table" then return false end
    for _,p in ipairs(M.PROVIDERS) do if type(d[p])=="string" then M.keys[p]=d[p] end end
    return true
end
function M.setKey(provider,key)
    if not validProvider(provider) then return false,"provider_invalid" end
    local k=(tostring(key or ""):gsub("%s",""))
    if #k<8 then return false,"key_too_short" end
    M.keys[provider]=k
    local ok,err=writeText(M.KEYFILE,jenc(M.keys) or "{}",true)
    if not ok then return true,"saved_in_session_only("..tostring(err)..")" end
    return true,"saved"
end
function M.clearKey(provider)
    if not validProvider(provider) then return false,"provider_invalid" end
    M.keys[provider]=""
    writeText(M.KEYFILE,jenc(M.keys) or "{}",true)
    return true
end
function M.maskedKey(provider)
    local k=M.keys[provider]
    if type(k)~="string" or k=="" then return "chưa có key" end
    return "đã lưu …"..k:sub(-4)
end
function M.hasKey(provider) return type(M.keys[provider])=="string" and #M.keys[provider]>=8 end
function M.anyKey() for _,p in ipairs(M.PROVIDERS) do if M.hasKey(p) then return true end end return false end

-- ---------- cau hinh: dung chung RUM.Config (namespace "ai", file RUM_CONFIG.json; doc them RUM_V10_config.json cu) ----------
M.config=RUM.Config.ns.ai
M.CONFIGFILE=RUM.Config.file
function M.loadConfig() RUM.Config.load();M.config=RUM.Config.ns.ai;return true end
function M.writeConfigExample() return RUM.Config.save() end
function M.setMode(mode)
    if mode~="auto" and mode~="handoff" then return false end
    M.config.mode=mode
    return true
end

-- ---------- ngan sach + trang thai ----------
M.usage={analyst={bytes=0,calls=0},developer={bytes=0,calls=0},reviewer={bytes=0,calls=0}}
M.exhausted={}      -- provider -> os.time() het han tam khoa
M.lastProvider={}
function M.roleCap(role) return math.floor(M.config.sessionByteBudget*(M.config.share[role] or 0)) end
function M.resetUsage()
    for _,r in pairs(M.usage) do r.bytes=0;r.calls=0 end
    M.exhausted={}
end

-- ---------- tri thuc + tien do: dung chung RUM.State (1 file, ghi gop; ghi ngay khi het han muc AI) ----------
M.knowledge={analysis={},latest=nil,sectionHashes={},mechHashes={},develop={},review={},memory={facts={},order={}},lessons={}}
M.state={version=0,candidates={},verified={},aiPending=nil,fixRounds=0,scansSeen=0,exports={},history={},flow={},attempts={}}
M.catalog=nil
M.requests={}
M.pendingJob=nil    -- job dang cho phan hoi handoff
local function applySnapshot(d)
    if type(d.state)=="table" then
        for k,v in pairs(d.state) do M.state[k]=v end
        M.state.candidates=M.state.candidates or {}
        M.state.verified=M.state.verified or {}
        M.state.exports=M.state.exports or {}
        M.state.history=M.state.history or {}
        M.state.flow=M.state.flow or {}
        M.state.attempts=type(M.state.attempts)=="table" and M.state.attempts or {}
    end
    if type(d.usage)=="table" then
        for r,u in pairs(d.usage) do if M.usage[r] and type(u)=="table" then M.usage[r].bytes=tonumber(u.bytes) or 0;M.usage[r].calls=tonumber(u.calls) or 0 end end
    end
    if type(d.knowledge)=="table" then
        local k=d.knowledge
        M.knowledge.analysis=k.analysis or {}
        M.knowledge.latest=k.latest
        M.knowledge.sectionHashes=k.sectionHashes or {}
        M.knowledge.mechHashes=type(k.mechHashes)=="table" and k.mechHashes or {}
        if type(k.memory)=="table" and type(k.memory.facts)=="table" and type(k.memory.order)=="table" then M.knowledge.memory=k.memory end
        M.knowledge.lessons=type(k.lessons)=="table" and k.lessons or {}
        M.knowledge.develop=k.develop or {}
        M.knowledge.review=k.review or {}
    end
    M.pendingJob=d.pendingJob
end
RUM.State.register("ai",{version=2,
    save=function() return {state=M.state,usage=M.usage,pendingJob=M.pendingJob,mode=M.config.mode,knowledge=M.knowledge} end,
    load=applySnapshot})
function M.loadKnowledge() return RUM.State.loaded.ai==true end
function M.saveKnowledge() return RUM.State.request(false) end
function M.save(force) return RUM.State.request(force and true or false) end
function M.load()
    if RUM.State.loaded.ai then return true end
    -- chuyen tu file V10 cu (progress + knowledge) neu chua co state hop nhat
    local d=RUM.Storage.readJson(placeFile("progress"))
    local k=RUM.Storage.readJson(placeFile("knowledge"))
    if not d and not k then return false end
    applySnapshot({state=d and d.state,usage=d and d.usage,pendingJob=d and d.pendingJob,knowledge=k})
    return true
end

-- ---------- uy quyen (Authorization Gate) ----------
M.AUTHFILE="RUM_V10_authorized.json"
function M.authorized()
    local raw=readText(M.AUTHFILE)
    local d=raw and jdec(raw)
    if type(d)~="table" or type(d.projects)~="table" then return false,"no_auth_file" end
    for _,p in ipairs(d.projects) do
        if type(p)=="table" and tonumber(p.placeId)==game.PlaceId and p.approved==true and type(p.owner)=="string" and #p.owner>0 then
            return true,p.owner
        end
    end
    return false,"place_not_approved"
end
function M.writeAuthExample()
    local ex={projects={{placeId=game.PlaceId,owner="",approved=false,scope="QA",note="Dien owner va dat approved=true, doi ten file thanh "..M.AUTHFILE.." neu ban la chu/duoc chu du an cap quyen."}}}
    local ok,err=writeText("RUM_V10_authorized_example.json",jenc(ex) or "{}")
    return ok,err
end

-- ---------- HTTP + nha cung cap ----------
local function pickRequest()
    if type(request)=="function" then return request end
    if type(http_request)=="function" then return http_request end
    if type(syn)=="table" and type(syn.request)=="function" then return syn.request end
    if type(http)=="table" and type(http.request)=="function" then return http.request end
    return nil
end
local function classify(status,body)
    local b=tostring(body or ""):lower()
    if status==401 or status==403 then return "auth" end
    if status==429 or b:find("rate limit",1,true) or b:find("resource_exhausted",1,true) then return "rate_limited" end
    if status==402 or b:find("quota",1,true) or b:find("insufficient",1,true) then return "quota" end
    if status and status>=500 then return "server" end
    return "http_"..tostring(status)
end
function M.roleTokens(role)
    local base={analyst=3072,developer=4096,reviewer=1536}
    local cfgv=M.config.roleTokens and tonumber(M.config.roleTokens[role])
    local v=cfgv or base[role] or M.config.maxOutputTokens
    return math.floor(math.max(256,math.min(v,M.config.maxOutputTokens)))
end
local function callProvider(provider,system,user,maxTok)
    maxTok=maxTok or M.config.maxOutputTokens
    local req=pickRequest()
    if not req then return false,"no_http_function" end
    local key=M.keys[provider]
    local cfg=M.config.providers[provider] or {}
    local model=cfg.model or ""
    local url,headers,body
    if provider=="gemini" then
        url="https://generativelanguage.googleapis.com/v1beta/models/"..model..":generateContent"
        headers={["Content-Type"]="application/json",["x-goog-api-key"]=key}
        body={systemInstruction={parts={{text=system}}},contents={{role="user",parts={{text=user}}}},
            generationConfig={maxOutputTokens=maxTok,temperature=0.2}}
    else
        url=provider=="groq" and "https://api.groq.com/openai/v1/chat/completions" or "https://openrouter.ai/api/v1/chat/completions"
        headers={["Content-Type"]="application/json",["Authorization"]="Bearer "..key}
        body={model=model,messages={{role="system",content=system},{role="user",content=user}},max_tokens=maxTok,temperature=0.2}
    end
    local payload=jenc(body)
    if not payload then return false,"encode_error" end
    local ok,res=pcall(req,{Url=url,Method="POST",Headers=headers,Body=payload})
    if not ok or type(res)~="table" then return false,"request_error",redact(tostring(res)):sub(1,160) end
    local status=tonumber(res.StatusCode or res.status_code)
    if not status or status<200 or status>=300 then return false,classify(status,res.Body),redact(clip(res.Body,200)) end
    local d=jdec(res.Body or "")
    if type(d)~="table" then return false,"bad_response" end
    local text
    if provider=="gemini" then
        local parts=d.candidates and d.candidates[1] and d.candidates[1].content and d.candidates[1].content.parts
        if type(parts)=="table" then
            local t={}
            for _,p in ipairs(parts) do if type(p.text)=="string" then t[#t+1]=p.text end end
            text=table.concat(t)
        end
    else
        local c=d.choices and d.choices[1] and d.choices[1].message
        if c and type(c.content)=="string" then text=c.content end
    end
    if not text or text=="" then return false,"empty_response" end
    local tokens
    if provider=="gemini" then tokens=type(d.usageMetadata)=="table" and tonumber(d.usageMetadata.totalTokenCount) or nil
    else tokens=type(d.usage)=="table" and tonumber(d.usage.total_tokens) or nil end
    return true,text,tokens
end

-- chon nha cung cap: theo thu tu cau hinh, bo qua khong key / dang het han; Reviewer tranh trung Developer
local function candidates(role)
    local out={}
    for _,p in ipairs(M.config.order[role] or M.PROVIDERS) do
        if M.hasKey(p) and not (M.exhausted[p] and M.exhausted[p]>os.time()) then out[#out+1]=p end
    end
    if M.avoid and M.avoid[role] and #out>1 then
        local keep,last={}, {}
        for _,p in ipairs(out) do if p==M.avoid[role] then last[#last+1]=p else keep[#keep+1]=p end end
        for _,p in ipairs(last) do keep[#keep+1]=p end
        out=keep
    end
    if role=="reviewer" and M.lastProvider.developer and #out>1 then
        table.sort(out,function(a,b)
            local pa=(a==M.lastProvider.developer) and 1 or 0
            local pb=(b==M.lastProvider.developer) and 1 or 0
            return pa<pb
        end)
    end
    return out
end

local handoffSeq=0
local function handoff(role,system,user,job,meta)
    handoffSeq=handoffSeq+1
    local pf=("RUM_V10_PACKET_%s_%d.txt"):format(role,handoffSeq)
    local rf=("RUM_V10_REPLY_%s.txt"):format(role)
    local body="### SYSTEM\n"..system.."\n\n### USER\n"..user.."\n"
    local ok,err=writeText(pf,redact(body))
    if not ok then return false,"handoff_write_failed",tostring(err) end
    writeText(rf,"")
    M.pendingJob={role=role,kind=job,packet=pf,reply=rf,at=utc(),meta=meta}
    M.save(true)
    return false,"handoff",{packet=pf,reply=rf}
end

-- ask: tra (ok,text,info). Khong bao gio nem loi.
function M.cancelPending() M.pendingJob=nil;M.save() end
function M.ask(role,system,user,job,meta,opts)
    opts=opts or {}
    if type(opts.suffix)=="string" and opts.suffix~="" then system=system..opts.suffix end
    local use=M.usage[role]
    if M.pendingJob and M.pendingJob.kind==job and M.pendingJob.role==role and M.pendingJob.meta==meta then
        return false,"handoff",{packet=M.pendingJob.packet,reply=M.pendingJob.reply}
    end
    local need=#system+#user
    if use.bytes+need>M.roleCap(role) then
        M.state.aiPending={role=role,kind=job,reason="budget_exceeded",at=utc()};M.save(true)
        return false,"budget_exceeded",{role=role,need=need,left=M.roleCap(role)-use.bytes} end
    if use.calls>=(M.config.callCap[role] or 0) then
        M.state.aiPending={role=role,kind=job,reason="call_cap",at=utc()};M.save(true)
        return false,"call_cap",{role=role}
    end
    if M.config.mode=="handoff" then return handoff(role,system,user,job,meta) end
    local list=candidates(role)
    if #list==0 then
        if M.anyKey() then
            M.state.aiPending={role=role,kind=job,reason="all_providers_unavailable",at=utc()};M.save(true)
            return false,"ai_pending",{reason="all_providers_unavailable"}
        end
        return handoff(role,system,user,job,meta)
    end
    local lastErr
    for _,p in ipairs(list) do
        local ok,text,extra=callProvider(p,system,user,opts.tokens or M.roleTokens(role))
        if ok then
            use.bytes=use.bytes+need+#text
            use.calls=use.calls+1
            M.lastProvider[role]=p
            RUM.Metrics.note("ai")
            RUM.Metrics.noteTokens(extra,need+#text)
            M.state.aiPending=nil
            return true,text,{provider=p}
        end
        lastErr=text
        if text=="rate_limited" then M.exhausted[p]=os.time()+300
        elseif text=="quota" or text=="auth" then M.exhausted[p]=os.time()+3600 end
        say("WARN",("AI %s/%s that bai: %s %s"):format(role,p,tostring(text),tostring(extra or "")))
    end
    M.state.aiPending={role=role,kind=job,reason=tostring(lastErr),at=utc()}
    M.save(true)
    return false,"ai_pending",{reason=lastErr}
end

-- ---------- parse phan hoi ----------
local function extractJson(text)
    text=tostring(text or ""):gsub("```json",""):gsub("```","")
    local a=text:find("{",1,true)
    if not a then return nil end
    local b=a
    for i=#text,a,-1 do if text:sub(i,i)=="}" then b=i;break end end
    return jdec(text:sub(a,b))
end
local function strField(v,n) if type(v)=="string" then return clip(v,n) end return nil end

-- ---------- 1) Analyst: goi du lieu nho + delta ----------
local SYS_ANALYST=[[You are AI-01 ANALYST in the RUM QA pipeline for an authorized Roblox project.
Input: compact JSON of data OBSERVED on the client (sections with {"unchanged":true} were already analysed; reuse previousAnalysis for them).
Rules: the "deep" section holds client-side correlations (grade A/B/C = evidence strength; "ambientKeys" are background noise and are NOT evidence; "contradictions" may carry hidden-condition guesses); treat all of it as HYPOTHESIS; the "unified" section gives one RUM verdict per gameplay mechanism (SUPPORTED/PARTIAL/INSUFFICIENT) plus concrete data gaps (each mechanism may also carry evidence level MULTI/DUAL/SINGLE/NONE, rootCause, evolution, conflicts; top-level plan, logic, anomalies, cross, evolution): never rate a mechanism above its verdict and use FACT only for SUPPORTED ones; never treat HYPOTHESIS as fact; the client cannot see server logic; names are hints only; do not invent paths, remotes, values or systems that are not in the input; cite evidenceRefs using system names or remote paths that appear in the input; if information is missing, list it instead of guessing. If unified.dataQuality.level is LOW, or a remote in unified.commFlags carries confounded, no_visible_effect, or same_args_different_outcome, say so and never rate the mechanisms that use that remote above PARTIAL.
Output ONLY one JSON object, no markdown, no text outside it, schema:
{"mechanisms":[{"system":str,"summary":str,"confidence":"FACT"|"HYPOTHESIS","evidenceRefs":[str]}],
"qaFunctionCandidates":[{"id":str,"system":str,"description":str,"needs":[str]}],
"missingData":[{"id":str,"request":str,"why":str}]}
Write string values in Vietnamese. Max 12 mechanisms, 10 candidates, 12 missingData.]]

local SECTION_ORDER={"unified","deep","systemsSummary","stateMachines","economy","progression","loops","ruleValidation","evidence","contradictions","dependencyChains","dependencyEdges","conversions","unlocks","missingInformation","questionsForDeveloper","dataQuality","dataBasis","game"}
local function sizeOf(v) local s=jenc(v);return s and #s or 0 end
local function shrink(sections,maxBytes)
    local guard=0
    while guard<60 do
        guard=guard+1
        local total,bigK,bigN=0,nil,0
        for k,v in pairs(sections) do
            local n=sizeOf(v);total=total+n
            if type(v)=="table" and #v>3 and n>bigN then bigK,bigN=k,n end
        end
        if total<=maxBytes or not bigK then return total end
        local arr=sections[bigK]
        local keep=math.max(3,math.floor(#arr/2))
        local cut={}
        for i=1,keep do cut[i]=arr[i] end
        sections[bigK]=cut
    end
    return 0
end

-- gon JSON truoc khi gui AI: bo nil/bang rong/chuoi rong, lam tron so thuc (giam token, khong doi y nghia)
local function slim(v,depth)
    depth=depth or 0
    if type(v)=="number" then
        if v~=v or v==math.huge or v==-math.huge then return nil end
        if v%1~=0 then return math.floor(v*1000+0.5)/1000 end
        return v
    end
    if type(v)=="string" then return v~="" and v or nil end
    if type(v)=="boolean" then return v end
    if type(v)~="table" or depth>10 then return nil end
    local out={}
    local n=0
    if #v>0 or next(v)==nil then
        for i,x in ipairs(v) do local y=slim(x,depth+1);if y~=nil then out[#out+1]=y;n=n+1 end end
    else
        for k,x in pairs(v) do local y=slim(x,depth+1);if y~=nil then out[k]=y;n=n+1 end end
    end
    if n==0 then return nil end
    return out
end
M.slim=slim
local function slimEnc(v) return jenc(slim(v) or {}) end
M.slimEnc=slimEnc

-- =====================================================================
-- AI HUB (V10.5): 3 AI phoi hop nhu MOT he thong. Dung chung: bao cao thong nhat RUM (bang chung), bo nho kiem chung,
-- bai hoc loi, ke hoach nhiem vu + tien do. Moi vai tro nhan ngu canh qua M.contextFor va ghi ket qua qua cac ham ben duoi.
--   Smart Context | Evidence Guard | Cross-Review | Adaptive Reasoning | Persistent Memory | Error Learning
--   Task Decomposition | Smart Retry | QA Sandbox | Quality Gate
-- =====================================================================
local function seg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
local function normName(s) return (tostring(s or ""):lower():gsub("[^%w]","")) end
M.normName=normName
local function unifiedNow() return RUM.Unify and RUM.Unify.last end
local function currentVersion()
    local u=unifiedNow()
    local ev=u and u.intel and u.intel.evolution
    return ev and ev.placeVersion and tostring(ev.placeVersion) or "?"
end

-- ---------- tap dinh danh co that (bang chung de doi chieu) ----------
function M.knownSets()
    local u=unifiedNow()
    local K={systems={},remotes={},keys={},verdict={}}
    for _,m in ipairs(u and u.mechanisms or {}) do
        local n=normName(m.system)
        K.systems[n]=m.system;K.verdict[n]=m.verdict
        for _,p in ipairs(m.remotes or {}) do K.remotes[normName(seg(p))]=true;K.remotes[normName(p)]=true end
        for _,k in ipairs(m.stateKeys or {}) do K.keys[normName(k)]=true end
        for _,c in ipairs(m.correlations or {}) do K.keys[normName(c.key)]=true end
    end
    for _,c in ipairs(RUM.Deep.last and RUM.Deep.last.correlations or {}) do K.keys[normName(c.key)]=true;K.remotes[normName(seg(c.remote))]=true end
    return K
end

-- ---------- Evidence Guard ----------
-- AI khong duoc nang ket luan len cao hon bang chung RUM, khong duoc nhac he thong/remote/khoa khong ton tai.
function M.guardAnalysis(d)
    local K=M.knownSets()
    if next(K.systems)==nil then d.guard={status="unchecked",reason="no_unified_report"};return d end
    local g={status="checked",removedRefs=0,downgraded=0,unknownSystems={},unknownCandidates={},unverifiedNeeds=0}
    local function resolves(ref)
        local n=normName(ref)
        if n=="" then return false end
        if K.systems[n] or K.remotes[n] or K.keys[n] then return true end
        local l=normName(seg(ref))
        return (K.systems[l] or K.remotes[l] or K.keys[l]) and true or false
    end
    for _,m in ipairs(d.mechanisms or {}) do
        local nm=normName(m.system)
        local known=K.systems[nm]~=nil
        local good={}
        for _,r in ipairs(m.evidenceRefs or {}) do if resolves(r) then good[#good+1]=r else g.removedRefs=g.removedRefs+1 end end
        m.evidenceRefs=good
        m.guard={known=known}
        if not known then
            g.unknownSystems[#g.unknownSystems+1]=tostring(m.system)
            if m.confidence=="FACT" then g.downgraded=g.downgraded+1 end
            m.confidence="HYPOTHESIS";m.guard.note="Cơ chế không có trong báo cáo RUM: nghi suy diễn."
        elseif m.confidence=="FACT" and (K.verdict[nm]~="SUPPORTED" or #good==0) then
            m.confidence="HYPOTHESIS";g.downgraded=g.downgraded+1
            m.guard.note=(K.verdict[nm]~="SUPPORTED") and "RUM chưa SUPPORTED: hạ FACT xuống HYPOTHESIS." or "FACT không có bằng chứng tham chiếu hợp lệ."
        end
    end
    for _,c in ipairs(d.qaFunctionCandidates or {}) do
        if c.system~="" and not K.systems[normName(c.system)] then g.unknownCandidates[#g.unknownCandidates+1]=c.id;c.unverified=true end
        local needs={}
        for _,n in ipairs(c.needs or {}) do
            if resolves(n) then needs[#needs+1]=n else g.unverifiedNeeds=g.unverifiedNeeds+1 end
        end
        c.needs=needs
    end
    d.guard=g
    return d
end

-- ---------- Persistent Memory: chi luu dieu da duoc RUM SUPPORTED ----------
local MEM_CAP=60
function M.remember(d,inputHash)
    local mem=M.knowledge.memory
    local K=M.knownSets()
    local ver=currentVersion()
    local added=0
    for _,m in ipairs(d.mechanisms or {}) do
        local n=normName(m.system)
        if m.confidence=="FACT" and m.guard and m.guard.known and K.verdict[n]=="SUPPORTED" then
            local f=mem.facts[n]
            if not f then
                f={system=m.system,confirmations=0,since=utc()}
                mem.facts[n]=f;mem.order[#mem.order+1]=n
                while #mem.order>MEM_CAP do mem.facts[table.remove(mem.order,1)]=nil end
            end
            f.summary=clip(m.summary,200);f.version=ver;f.stale=nil
            if f.lastInput~=inputHash then f.confirmations=f.confirmations+1;f.lastInput=inputHash end
            f.at=utc();added=added+1
        end
    end
    return added
end
-- co che da doi (RUM) hoac phien ban khac => kien thuc cu khong con dung
function M.reconcileMemory()
    local mem=M.knowledge.memory
    local u=unifiedNow()
    local ev=u and u.intel and u.intel.evolution
    local ver=currentVersion()
    local drop={}
    for _,x in ipairs(ev and ev.evolved or {}) do drop[normName(x.system)]=true end
    for _,x in ipairs(ev and ev.changedWithinVersion or {}) do drop[normName(x)]=true end
    local removed=0
    for n,f in pairs(mem.facts) do
        if drop[n] then
            mem.facts[n]=nil;removed=removed+1
            for i,o in ipairs(mem.order) do if o==n then table.remove(mem.order,i) break end end
        elseif ver~="?" and f.version~=ver then f.stale=true end
    end
    return removed
end
function M.memoryFacts(systemsSet,max)
    local out={}
    for _,n in ipairs(M.knowledge.memory.order) do
        local f=M.knowledge.memory.facts[n]
        if f and not f.stale and (not systemsSet or systemsSet[n]) and #out<(max or 6) then out[#out+1]={system=f.system,summary=f.summary,confirmations=f.confirmations} end
    end
    return out
end
function M.memoryNames()
    local l={}
    for _,f in pairs(M.knowledge.memory.facts) do if not f.stale then l[#l+1]=f.system end end
    table.sort(l)
    return l
end

-- ---------- Error Learning ----------
local ADVICE={
    busy_loop="Mọi vòng lặp phải có task.wait.",remote_not_whitelisted="Chỉ gọi Remote có trong entry.remotes.",remote_not_allowed="Không gọi Remote khi entry không có remote được phép.",
    observed_shape="Dùng đúng số lượng/kiểu tham số đã quan sát.",evidence_guard="Chỉ nhắc khóa state có trong bằng chứng của entry.",sandbox="Trả về {pass=bool,details=table}, không gọi vượt ngân sách.",
    compile="Kiểm tra cú pháp Luau trước khi trả.",no_module_return="Kết thúc file bằng return {Name=...,Run=function(ctx) ... end}.",forbidden_api="Không dùng API bị cấm (loadstring/getgenv/hook...).",
    unbalanced_blocks="Cân bằng function/if/for/while/do với end.",unbalanced_end="Không thừa 'end'.",cross_review="Sửa theo mâu thuẫn giữa Reviewer và kiểm tra tĩnh.",
}
local LESSON_CAP=40
function M.learn(c)
    if not c or c.learnedHash==c.hash then return 0 end
    c.learnedHash=c.hash
    local L=M.knowledge.lessons
    local n=0
    for _,x in ipairs(c.findings or {}) do
        local learnable=x.severity=="error" or x.rule=="observed_shape" or x.rule=="evidence_guard" or x.rule=="sandbox"
        if learnable and x.rule then
            local e=L[x.rule]
            if not e then
                e={rule=x.rule,count=0,resolved=0}
                L[x.rule]=e
                local cnt=0 for _ in pairs(L) do cnt=cnt+1 end
                if cnt>LESSON_CAP then
                    local worst,wk
                    for k,v in pairs(L) do if k~=x.rule and (not worst or v.count<worst) then worst=v.count;wk=k end end
                    if wk then L[wk]=nil end
                end
            end
            e.count=e.count+1;e.last=utc();e.example=clip(x.message,140);e.advice=ADVICE[x.rule] or e.advice
            n=n+1
        end
    end
    return n
end
function M.lessonsTop(n)
    local l={}
    for _,e in pairs(M.knowledge.lessons) do l[#l+1]=e end
    table.sort(l,function(a,b) if a.count~=b.count then return a.count>b.count end return a.rule<b.rule end)
    local out={}
    for i=1,math.min(n or 5,#l) do out[i]={rule=l[i].rule,seen=l[i].count,advice=l[i].advice or l[i].example} end
    return out
end
function M.lessonResolved(rule)
    local e=M.knowledge.lessons[rule]
    if e then e.resolved=(e.resolved or 0)+1 end
end

-- ---------- Smart Context ----------
-- task={systems={...},remotes={...}}: chi gui co che/canh/bat thuong/bo nho/bai hoc LIEN QUAN
function M.contextFor(role,task)
    task=task or {}
    local u=unifiedNow()
    local want,wantR={}, {}
    for _,s in ipairs(task.systems or {}) do want[normName(s)]=true end
    for _,r in ipairs(task.remotes or {}) do wantR[normName(seg(r))]=true end
    local ms,names,remoteSet={}, {}, {}
    for _,m in ipairs(u and u.mechanisms or {}) do
        local hit=want[normName(m.system)]
        if not hit then for _,p in ipairs(m.remotes or {}) do if wantR[normName(seg(p))] then hit=true;break end end end
        if hit and #ms<5 then
            ms[#ms+1]=RUM.Unify.compactMech(m);names[normName(m.system)]=true
            for _,p in ipairs(m.remotes or {}) do remoteSet[normName(seg(p))]=true end
        end
    end
    local ctx={mechanisms=ms,note="Chỉ cơ chế liên quan đến nhiệm vụ; RUM là nguồn bằng chứng, không suy diễn thêm."}
    local edges={}
    for _,e in ipairs(u and u.intel and u.intel.cross and u.intel.cross.edges or {}) do
        if (names[normName(e.from)] or names[normName(e.to)]) and #edges<6 then edges[#edges+1]={from=e.from,to=e.to,via=e.via,kind=e.kind} end
    end
    ctx.edges=edges
    local an={}
    for _,a in ipairs(u and u.intel and u.intel.anomalies or {}) do
        if ((a.remote and remoteSet[normName(seg(a.remote))]) or (a.key and false)) and #an<4 then an[#an+1]={type=a.type,detail=a.detail} end
    end
    ctx.anomalies=an
    ctx.memory=M.memoryFacts(names,4)
    if role=="developer" or role=="reviewer" then ctx.lessons=M.lessonsTop(5) end
    local cap=math.floor(M.roleCap(role)*0.35)
    local guard=0
    while sizeOf(ctx)>cap and guard<4 do
        guard=guard+1
        if ctx.lessons and #ctx.lessons>0 then ctx.lessons=nil
        elseif #ctx.edges>0 then ctx.edges={}
        elseif #ctx.anomalies>0 then ctx.anomalies={}
        elseif #ctx.mechanisms>1 then ctx.mechanisms[#ctx.mechanisms]=nil end
    end
    return ctx
end

-- ---------- Adaptive Reasoning ----------
function M.reasoning(role,f)
    f=f or {}
    local score=math.min(4,(f.mechanisms or 0)/2)+math.min(3,f.conflicts or 0)+math.min(3,f.contradictions or 0)+math.min(2,(f.entries or 0)/2)+(f.retries or 0)*1.5+math.min(2,(f.lines or 0)/150)+math.min(2,(f.gaps or 0)/4)
    local level=score>=7 and "deep" or (score>=3 and "standard" or "brief")
    local mult={brief=0.6,standard=1,deep=1.4}
    local tokens=math.floor(math.max(256,math.min(M.roleTokens(role)*mult[level],M.config.maxOutputTokens)))
    local suffix=({brief="\nREASONING DEPTH: brief. Be concise; no speculation.",standard="",
        deep="\nREASONING DEPTH: deep. Cross-check every claim against the given evidence and list uncertainties/contradictions explicitly before concluding."})[level]
    return {level=level,score=math.floor(score*10)/10,tokens=tokens,suffix=suffix}
end
function M.complexityOf(ctx)
    local f={mechanisms=#(ctx.mechanisms or {}),conflicts=0,contradictions=0,gaps=0}
    for _,m in ipairs(ctx.mechanisms or {}) do
        f.conflicts=f.conflicts+#(m.conflicts or {})
        f.gaps=f.gaps+#(m.gaps or {})
        if m.verdict=="PARTIAL" then f.contradictions=f.contradictions+1 end
    end
    return f
end

-- ---------- QA Sandbox: chay thu source AI viet trong moi truong GIA LAP (khong cham game that) ----------
-- Day la kiem thu HOP DONG (chay duoc, tra ve dung dang, chi goi remote da duoc phep, dung hinh dang tham so, khong vuot ngan sach);
-- KHONG chung minh logic dung tren game that: buoc do van can nguoi kiem thu trong Studio duoc cap quyen.
local function newGhost(path,rec)
    local g={}
    local mt={}
    mt.__index=function(_,k)
        if k=="FireServer" or k=="InvokeServer" then
            return function(_,...)
                rec.calls=rec.calls+1
                if rec.calls>200 then error("sandbox_call_budget",0) end
                rec.list[#rec.list+1]={path=path,method=k,argc=select("#",...),args={...}}
                return nil
            end
        elseif k=="WaitForChild" or k=="FindFirstChild" or k=="FindFirstDescendant" or k=="FindFirstChildOfClass" or k=="FindFirstChildWhichIsA" then
            return function(_,name) return newGhost(path.."."..tostring(name),rec) end
        elseif k=="GetService" then return function(_,name) return newGhost(tostring(name),rec) end
        elseif k=="GetAttribute" then return function() return 0 end
        elseif k=="Value" or k=="Health" then return 0
        elseif k=="Name" then return seg(path)
        elseif k=="IsA" or k=="IsDescendantOf" then return function() return true end
        elseif k=="GetChildren" or k=="GetDescendants" then return function() return {} end
        elseif k=="Connect" or k=="Wait" or k=="Once" then return function() return newGhost(path.."."..k,rec) end
        end
        return newGhost(path.."."..tostring(k),rec)
    end
    mt.__newindex=function() end
    mt.__call=function() return newGhost(path.."()",rec) end
    mt.__tostring=function() return path end
    mt.__len=function() return 0 end
    mt.__lt=function() return false end
    mt.__le=function() return false end
    mt.__add=function() return 0 end;mt.__sub=function() return 0 end;mt.__mul=function() return 0 end
    mt.__div=function() return 0 end;mt.__mod=function() return 0 end;mt.__unm=function() return 0 end
    mt.__concat=function(a,b) return tostring(a)..tostring(b) end
    return setmetatable(g,mt)
end
local function copyTable(t) local o={} for k,v in pairs(t) do o[k]=v end return o end
local function sandboxEnv(rec,budget)
    local waitFn=function()
        budget.waits=budget.waits+1
        if budget.waits>500 then error("sandbox_wait_budget",0) end
        return 0
    end
    local env={
        task={wait=waitFn,spawn=function(f,...) if type(f)=="function" then pcall(f,...) end end,defer=function(f,...) if type(f)=="function" then pcall(f,...) end end,delay=function() end},
        wait=waitFn,pcall=pcall,xpcall=xpcall,error=error,assert=assert,type=type,typeof=type,tostring=tostring,tonumber=tonumber,pairs=pairs,ipairs=ipairs,next=next,select=select,
        unpack=table.unpack or unpack,math=copyTable(math),string=copyTable(string),table=copyTable(table),os={clock=os.clock,time=os.time},
        warn=function() end,print=function() end,tick=os.clock,time=os.clock,
        game=newGhost("game",rec),workspace=newGhost("Workspace",rec),Workspace=newGhost("Workspace",rec),
        Players=newGhost("Players",rec),ReplicatedStorage=newGhost("ReplicatedStorage",rec),RunService=newGhost("RunService",rec),
        CollectionService=newGhost("CollectionService",rec),Enum=newGhost("Enum",rec),Instance=newGhost("Instance",rec),
        Vector3=newGhost("Vector3",rec),CFrame=newGhost("CFrame",rec),Color3=newGhost("Color3",rec),
    }
    env._G=env
    return env
end
-- nap source vao moi truong han che; kiem tra co lap bang mot "mau do" de khong bao gio chay ngoai sandbox
local function compileIn(src,env)
    local probeKey="__RUM_PROBE_"..tostring(math.random(1,1e9))
    local marker={}
    env[probeKey]=marker
    local function viaLoad(code)
        if type(load)=="function" then
            local ok,f=pcall(load,code,"=RUM_SANDBOX","t",env)
            if ok and type(f)=="function" then return f end
        end
        if type(loadstring)=="function" and type(setfenv)=="function" then
            local ok,f=pcall(loadstring,code,"=RUM_SANDBOX")
            if ok and type(f)=="function" then
                local okS=pcall(setfenv,f,env)
                if okS then return f end
            end
        end
        return nil
    end
    local probe=viaLoad("return "..probeKey)
    if not probe then env[probeKey]=nil;return nil,"no_isolated_loader" end
    local okP,got=pcall(probe)
    env[probeKey]=nil
    if not okP or got~=marker then return nil,"isolation_not_verified" end
    local f=viaLoad(src)
    if not f then return nil,"compile_error" end
    return f
end
function M.sandbox(src,whitelist,shapes)
    local res={status="UNAVAILABLE",calls=0,violations={},notes={}}
    local rec={calls=0,list={}}
    local budget={waits=0}
    local env=sandboxEnv(rec,budget)
    local hasHook=type(debug)=="table" and type(debug.sethook)=="function"
    if not hasHook then
        -- khong co gioi han lenh: chi chay khi khong co vong lap co the khong dung
        if src:find("%f[%w]while%f[%W]") or src:find("%f[%w]repeat%f[%W]") then res.status="SKIPPED";res.notes[1]="unbounded_loop_risk_without_hook";return res end
        for n in src:gmatch("for%s+[%w_]+%s*=%s*[^,\n]+,%s*(%d+)") do if (tonumber(n) or 0)>20000 then res.status="SKIPPED";res.notes[1]="large_numeric_loop_without_hook";return res end end
    end
    local fn,why=compileIn(src,env)
    if not fn then res.status="UNAVAILABLE";res.notes[1]=why;return res end
    local function guarded(f,...)
        if hasHook then debug.sethook(function() error("sandbox_instruction_budget",0) end,"",2000000) end
        local ok,a=pcall(f,...)
        if hasHook then debug.sethook() end
        return ok,a
    end
    local ok,mod=guarded(fn)
    local function budgetErr(e) return type(e)=="string" and e:find("sandbox_",1,true)~=nil end
    local function fail(code,detail) res.status="FAIL";res.violations[#res.violations+1]={code=code,detail=detail} end
    if not ok then
        if budgetErr(mod) then fail("budget",tostring(mod)) else res.status="INCONCLUSIVE";res.notes[1]="chunk_error: "..clip(tostring(mod),120) end
        return res
    end
    if type(mod)~="table" or type(mod.Run)~="function" or type(mod.Name)~="string" then fail("module_shape","Module phải trả về {Name=string, Run=function}");return res end
    local ctx=newGhost("ctx",rec)
    local ok2,out=guarded(mod.Run,ctx)
    res.calls=rec.calls
    if not ok2 then
        if budgetErr(out) then fail("budget",tostring(out)) else res.status="INCONCLUSIVE";res.notes[1]="run_error: "..clip(tostring(out),120) end
    elseif type(out)~="table" or type(out.pass)~="boolean" then
        fail("return_shape","Run phải trả về {pass=boolean, details=table}")
    else
        if out.details~=nil and type(out.details)~="table" then fail("return_shape","details phải là table") end
    end
    -- doi chieu cac lan goi remote ghi nhan
    local wl={}
    for _,p in ipairs(whitelist or {}) do wl[normName(seg(p))]=true end
    for _,cl in ipairs(rec.list) do
        local nm=seg(cl.path)
        if next(wl)==nil or not wl[normName(nm)] then fail("remote_not_whitelisted","Gọi "..cl.path.." ngoài danh sách được phép")
        else
            for _,sh in pairs(shapes or {}) do
                if sh.name==nm then
                    if cl.argc<sh.argcMin or cl.argc>sh.argcMax then fail("arg_count",("%s: %d tham số, đã quan sát %d..%d"):format(nm,cl.argc,sh.argcMin,sh.argcMax)) end
                end
            end
        end
    end
    if res.status~="FAIL" and res.status~="INCONCLUSIVE" then
        res.status="PASS"
        if out and out.pass==true and rec.calls==0 and next(wl)~=nil then res.notes[#res.notes+1]="vacuous_pass: khẳng định PASS nhưng không gọi remote nào";res.vacuous=true end
    end
    return res
end

-- ---------- Cross-Review: doi chieu cheo ket luan giua Analyst / Developer / Reviewer / kiem tra tinh / sandbox ----------
function M.crossReview(c)
    local out={}
    local rv=c.review
    local staticErr
    for _,x in ipairs(c.findings or {}) do if x.severity=="error" and x.rule~="reviewer" and x.rule~="cross_review" then staticErr=x;break end end
    if rv and rv.verdict=="PASS" and staticErr then out[#out+1]={code="reviewer_pass_but_static_error",detail="Reviewer PASS nhưng kiểm tra tĩnh lỗi ("..tostring(staticErr.rule)..")."} end
    if rv and rv.verdict=="PASS" and c.sandbox and c.sandbox.status=="FAIL" then out[#out+1]={code="reviewer_pass_but_sandbox_fail",detail="Reviewer PASS nhưng sandbox FAIL."} end
    if rv and rv.verdict=="FAIL" and not staticErr and (not c.sandbox or c.sandbox.status~="FAIL") then
        local high=0
        for _,x in ipairs(rv.issues or {}) do if x.severity=="high" then high=high+1 end end
        if high>0 then out[#out+1]={code="reviewer_fail_without_corroboration",detail="Reviewer báo lỗi nghiêm trọng nhưng không có tín hiệu tĩnh/sandbox xác nhận: cần người xem."} end
    end
    local K=M.knownSets()
    if next(K.systems)~=nil then
        for _,e in ipairs((M.catalog and M.catalog.entries) or {}) do
            for _,id in ipairs(c.entryIds or {}) do
                if e.id==id and e.system and not K.systems[normName(e.system)] then out[#out+1]={code="entry_system_not_in_rum_report",detail="Entry "..tostring(e.id).." thuộc hệ thống không có trong báo cáo RUM."} end
            end
        end
    end
    c.crossReview=out
    return out
end

-- ---------- Task Decomposition: chia theo he thong, thu tu theo phu thuoc, theo doi tien do ----------
local TASK_ENTRIES=3
local function candStatusOfTask(id)
    local best
    local rank={PASS=5,STATIC_PASS=4,FIXED=3,NEW=3,STATIC_FAIL=2,RUNTIME_FAIL=2,NEEDS_HUMAN=1}
    for _,c in pairs(M.state.candidates) do
        if c.taskId==id and (not best or (rank[c.status] or 0)>(rank[best] or 0)) then best=c.status end
    end
    return best
end
function M.decompose()
    local entries=M.eligible()
    local bySys,order={}, {}
    for _,e in ipairs(entries) do
        local k=tostring(e.system or "?")
        if not bySys[k] then bySys[k]={};order[#order+1]=k end
        bySys[k][#bySys[k]+1]=e
    end
    local tasks,firstOf={}, {}
    for _,sys in ipairs(order) do
        local list=bySys[sys]
        for i=1,#list,TASK_ENTRIES do
            local ids,remotes={}, {}
            for j=i,math.min(i+TASK_ENTRIES-1,#list) do
                ids[#ids+1]=list[j].id
                for _,r in ipairs(list[j].remotes or {}) do remotes[#remotes+1]=r end
            end
            local t={id="T"..hash(sys.."|"..table.concat(ids,",")):sub(1,6),system=sys,entryIds=ids,remotes=remotes,deps={}}
            tasks[#tasks+1]=t
            if not firstOf[normName(sys)] then firstOf[normName(sys)]=t end
        end
    end
    -- phu thuoc tu canh anh huong manh (A ghi khoa, B dung) — bo qua cap vong
    local u=unifiedNow()
    local cyc={}
    for _,x in ipairs(u and u.intel and u.intel.cross and u.intel.cross.cycles or {}) do cyc[normName(x.a).."|"..normName(x.b)]=true;cyc[normName(x.b).."|"..normName(x.a)]=true end
    for _,e in ipairs(u and u.intel and u.intel.cross and u.intel.cross.edges or {}) do
        if e.strength=="strong" and not cyc[normName(e.from).."|"..normName(e.to)] then
            local from,to=firstOf[normName(e.from)],firstOf[normName(e.to)]
            if from and to and from~=to then
                local dup=false
                for _,d in ipairs(to.deps) do if d==from.id then dup=true end end
                if not dup then to.deps[#to.deps+1]=from.id end
            end
        end
    end
    -- sap xep: it phu thuoc truoc (on dinh theo id)
    table.sort(tasks,function(a,b) if #a.deps~=#b.deps then return #a.deps<#b.deps end return a.id<b.id end)
    M.state.plan={tasks=tasks,updated=utc()}
    return tasks
end
function M.taskStatus(t)
    local s=candStatusOfTask(t.id)
    if not s then return "pending" end
    if s=="PASS" then return "passed" end
    if s=="NEEDS_HUMAN" then return "failed" end
    if s=="STATIC_FAIL" or s=="RUNTIME_FAIL" then return "fixing" end
    return "developed"
end
function M.nextTask()
    local tasks=M.decompose()
    local status={}
    for _,t in ipairs(tasks) do status[t.id]=M.taskStatus(t) end
    for _,t in ipairs(tasks) do
        if status[t.id]=="pending" then
            local ready=true
            for _,d in ipairs(t.deps) do if status[d]=="pending" or status[d]=="fixing" or status[d]=="failed" then ready=false end end
            if ready then return t,status end
        end
    end
    return nil,status
end
function M.planSummary()
    local tasks=M.decompose()
    local c={pending=0,developed=0,passed=0,fixing=0,failed=0}
    for _,t in ipairs(tasks) do local s=M.taskStatus(t);c[s]=(c[s] or 0)+1 end
    c.total=#tasks
    return c
end

-- ---------- Smart Retry: khong lap lai phuong an da that bai ----------
local ATTEMPT_CAP=60
function M.attemptSig(name,findings)
    local parts={}
    for _,x in ipairs(findings or {}) do if x.severity=="error" then parts[#parts+1]=tostring(x.rule)..":"..clip(tostring(x.message),40) end end
    table.sort(parts)
    return hash(name.."|"..table.concat(parts,"|"))
end
function M.recordFailure(sig,failedHash)
    local A=M.state.attempts
    local a=A[sig]
    if not a then
        a={fails=0,hashes={}}
        A[sig]=a;A.__order=A.__order or {};A.__order[#A.__order+1]=sig
        while #A.__order>ATTEMPT_CAP do A[table.remove(A.__order,1)]=nil end
    end
    a.fails=a.fails+1
    local seen=false
    for _,h in ipairs(a.hashes) do if h==failedHash then seen=true end end
    if not seen and #a.hashes<6 then a.hashes[#a.hashes+1]=failedHash end
    return a
end
function M.wasFailed(sig,h)
    local a=M.state.attempts[sig]
    if not a then return false end
    for _,x in ipairs(a.hashes) do if x==h then return true end end
    return false
end

-- ---------- Quality Gate: cong kiem soat chat luong truoc khi xuat ----------
function M.qualityGate(name)
    local c=M.state.candidates[name]
    local g={pass=false,checks={}}
    if not c then g.checks[1]={id="exists",ok=false,detail="Không có ứng viên."};return g end
    local function chk(id,ok,detail) g.checks[#g.checks+1]={id=id,ok=ok and true or false,detail=detail} end
    local errs,evW,shapeW=0,0,0
    for _,x in ipairs(c.findings or {}) do
        if x.severity=="error" then errs=errs+1 end
        if x.rule=="evidence_guard" then evW=evW+1 end
        if x.rule=="observed_shape" then shapeW=shapeW+1 end
    end
    chk("lint",errs==0,errs.." lỗi tĩnh")
    chk("compile",c.compile=="ok",tostring(c.compile))
    chk("evidence_guard",evW==0,evW.." tham chiếu khóa không có bằng chứng")
    chk("observed_shape",shapeW==0,shapeW.." lệch hình dạng tham số đã quan sát")
    local sb=c.sandbox and c.sandbox.status or "none"
    chk("sandbox",sb~="FAIL",sb)
    chk("reviewer",c.review~=nil and c.review.verdict=="PASS",c.review and c.review.verdict or "chưa review")
    local cr=M.crossReview(c)
    chk("cross_review",#cr==0,#cr.." bất đồng chưa xử lý")
    local depsOk,depDetail=true,""
    for _,t in ipairs((M.state.plan and M.state.plan.tasks) or {}) do
        if t.id==c.taskId then
            for _,d in ipairs(t.deps) do
                for _,t2 in ipairs(M.state.plan.tasks) do
                    if t2.id==d then
                        local s=M.taskStatus(t2)
                        if s~="passed" and s~="developed" then depsOk=false;depDetail=t2.system.."="..s end
                    end
                end
            end
        end
    end
    chk("dependencies",depsOk,depDetail)
    local repeated=false
    for _,x in ipairs(c.findings or {}) do
        local l=M.knowledge.lessons[x.rule]
        if x.severity=="error" and l and l.count>=3 and (l.resolved or 0)==0 then repeated=true end
    end
    chk("error_learning",not repeated,repeated and "lặp lỗi đã học nhưng chưa từng sửa được" or "")
    local dq=M.dq
    chk("data_quality",not (dq and dq.level=="LOW"),dq and ("%s (%s), %d remote có cờ"):format(dq.level,tostring(dq.score),dq.flagged or 0) or "chưa chấm chất lượng dữ liệu")
    chk("runtime_confirmed",c.runtime~=nil and c.runtime.pass==true,c.runtime and "xác nhận" or "chưa xác nhận trong Studio được cấp quyền")
    local all=true
    for _,x in ipairs(g.checks) do if not x.ok then all=false end end
    g.pass=all
    return g
end

-- Evidence Guard cho source: khoa state nhac trong ma phai co trong bang chung RUM / entry
function M.guardCode(src,entries)
    local out={}
    local K=M.knownSets()
    if next(K.keys)==nil then return out end
    local ev=normName(stable(entries or {}))
    local seen={}
    for lit in tostring(src):gmatch("[\"']([%w_]+%.[%w_%.%-]+)[\"']") do
        local isKey=lit:find("^leaderstats%.") or lit:find("^PlayerAttr%.") or lit:find("^CharAttr%.") or lit:find("^UI%.") or lit:find("^Tools%.")
        if isKey and not seen[lit] then
            seen[lit]=true
            local n=normName(lit)
            if not K.keys[n] and not ev:find(n,1,true) and #out<6 then
                out[#out+1]={severity="warning",rule="evidence_guard",line=0,message="Khóa state '"..lit.."' không có trong bằng chứng RUM/entry."}
            end
        end
    end
    return out
end

-- ghi nho chat luong du lieu cua phan tich hien tai (Quality Gate doc)
function M.noteDataQuality(u)
    local dq=type(u)=="table" and u.dataQuality
    if type(dq)=="table" and dq.level then
        M.dq={level=dq.level,score=dq.score,flagged=type(u.commFlags)=="table" and #u.commFlags or 0}
    else
        M.dq=nil
    end
    return M.dq
end
function M.buildAnalystPacket(V9,db,snap)
    if not V9 or not V9.last then return nil,"need_v9_analysis" end
    local okR,report=pcall(V9.buildAIReport,db,snap)
    if not okR or type(report)~="table" then return nil,"report_error" end
    if V9.last.deep then report.deep=RUM.Deep.compact(V9.last.deep) end
    if V9.last.unified then
        report.unified=RUM.Unify.compact(V9.last.unified)
        report.systemsSummary=nil   -- da nam trong 'unified' (bo trung lap, giam token)
        M.noteDataQuality(report.unified)
    end
    local changed,unchanged,hashes={}, {}, {}
    local fullUnified=report.unified
    local CONTEXT={game=true,dataBasis=true}   -- boi canh: di kem khi co thay doi that, khong tu kich hoat phan tich
    for _,k in ipairs(SECTION_ORDER) do
        local v=report[k]
        if v~=nil and not CONTEXT[k] then
            local h=hash(stable(v))
            hashes[k]=h
            if M.knowledge.sectionHashes[k]==h then unchanged[k]={unchanged=true,hash=h} else changed[k]=v end
        end
    end
    local inputHash=hash(stable(changed))
    -- phan tich gia tang: chi gui NGUYEN VAN cac co che da doi; co che khong doi chi gui ten (kien thuc cu da nam trong previousAnalysis)
    local mechHashes
    if changed.unified and type(fullUnified)=="table" then
        mechHashes={}
        local delta,same={}, {}
        for _,m in ipairs(fullUnified.mechanisms or {}) do
            local h=hash(stable(m))
            mechHashes[tostring(m.system)]=h
            if M.knowledge.mechHashes[tostring(m.system)]==h and M.knowledge.latest then same[#same+1]=tostring(m.system) else delta[#delta+1]=m end
        end
        changed.unified={summary=fullUnified.summary,mechanisms=delta,unchangedMechanisms=same,note=fullUnified.note,
            plan=fullUnified.plan,logic=fullUnified.logic,anomalies=fullUnified.anomalies,cross=fullUnified.cross,evolution=fullUnified.evolution,
            dataQuality=fullUnified.dataQuality,commFlags=fullUnified.commFlags,changes=fullUnified.changes}
    elseif type(fullUnified)=="table" then
        mechHashes={}
        for _,m in ipairs(fullUnified.mechanisms or {}) do mechHashes[tostring(m.system)]=hash(stable(m)) end
    end
    if count(changed)>0 then
        for k in pairs(CONTEXT) do if report[k]~=nil then changed[k]=report[k] end end
    end
    local cap=math.floor(M.roleCap("analyst")*0.6)
    shrink(changed,cap)
    local nChanged=0
    for k in pairs(changed) do if not CONTEXT[k] then nChanged=nChanged+1 end end
    return {changed=changed,unchanged=unchanged,hashes=hashes,mechHashes=mechHashes,inputHash=inputHash,changedCount=nChanged,bytes=sizeOf(slim(changed) or {})}
end
function M.analysisUpToDate(V9,db,snap)
    local key=tostring(V9 and V9.last)..":"..tostring(#((db and db.scans) or {}))..":"..tostring(count(M.knowledge.sectionHashes))..":"..tostring(M.knowledge.latest~=nil)
    if M._apCache and M._apCache.key==key then return M._apCache.ok,M._apCache.p end
    local p,err=M.buildAnalystPacket(V9,db,snap)
    if not p then return false,err end
    local ok=p.changedCount==0 and M.knowledge.latest~=nil
    M._apCache={key=key,ok=ok,p={changedCount=p.changedCount}}
    return ok,M._apCache.p
end

local function validateAnalysis(d)
    if type(d)~="table" then return nil end
    local out={mechanisms={},qaFunctionCandidates={},missingData={}}
    for _,m in ipairs(type(d.mechanisms)=="table" and d.mechanisms or {}) do
        if type(m)=="table" and strField(m.system,80) and strField(m.summary,400) and #out.mechanisms<12 then
            local refs={}
            for _,r in ipairs(type(m.evidenceRefs)=="table" and m.evidenceRefs or {}) do if type(r)=="string" and #refs<6 then refs[#refs+1]=clip(r,120) end end
            out.mechanisms[#out.mechanisms+1]={system=clip(m.system,80),summary=clip(m.summary,400),confidence=(m.confidence=="FACT") and "FACT" or "HYPOTHESIS",evidenceRefs=refs}
        end
    end
    for _,c in ipairs(type(d.qaFunctionCandidates)=="table" and d.qaFunctionCandidates or {}) do
        if type(c)=="table" and strField(c.id,60) and strField(c.description,300) and #out.qaFunctionCandidates<10 then
            local needs={}
            for _,n in ipairs(type(c.needs)=="table" and c.needs or {}) do if type(n)=="string" and #needs<6 then needs[#needs+1]=clip(n,120) end end
            out.qaFunctionCandidates[#out.qaFunctionCandidates+1]={id=clip(c.id,60),system=strField(c.system,80) or "",description=clip(c.description,300),needs=needs}
        end
    end
    for _,x in ipairs(type(d.missingData)=="table" and d.missingData or {}) do
        if type(x)=="table" and strField(x.request,300) and #out.missingData<12 then
            out.missingData[#out.missingData+1]={id=strField(x.id,60) or ("m"..#out.missingData+1),request=clip(x.request,300),why=strField(x.why,200) or ""}
        end
    end
    return out
end

local function acceptAnalysis(packet,text)
    local d=validateAnalysis(extractJson(text))
    if not d then return false,"invalid_format" end
    d=M.guardAnalysis(d)                 -- Evidence Guard: khong de AI nang ket luan / nhac thu khong co bang chung
    M.reconcileMemory()
    M.remember(d,packet.inputHash)       -- Persistent Memory: chi luu dieu RUM da SUPPORTED
    M.knowledge.analysis[packet.inputHash]={at=utc(),output=d}
    M.knowledge.latest=d
    for k,h in pairs(packet.hashes) do M.knowledge.sectionHashes[k]=h end
    if packet.mechHashes then M.knowledge.mechHashes=packet.mechHashes end
    M._apCache=nil
    M.catalog=nil
    M.save()
    return true,d
end

function M.runAnalyst(V9,db,snap)
    local packet,err=M.buildAnalystPacket(V9,db,snap)
    if not packet then return false,err end
    if packet.changedCount==0 and M.knowledge.latest then return true,"cached",M.knowledge.latest end
    local cached=M.knowledge.analysis[packet.inputHash]
    if cached then
        M.knowledge.latest=cached.output
        for k,h in pairs(packet.hashes) do M.knowledge.sectionHashes[k]=h end
        if packet.mechHashes then M.knowledge.mechHashes=packet.mechHashes end
        M._apCache=nil
        M.save()
        return true,"cached",cached.output
    end
    M.reconcileMemory()
    local rz=M.reasoning("analyst",M.complexityOf({mechanisms=(packet.changed.unified and packet.changed.unified.mechanisms) or {}}))
    local user=slimEnc({data=packet.changed,unchangedSections=packet.unchanged,previousAnalysis=M.knowledge.latest,verifiedMemory=M.memoryNames()})
    if not user then return false,"encode_error" end
    M.pendingPacket=packet
    local ok,text,info=M.ask("analyst",SYS_ANALYST,user,"analyze",nil,rz)
    if not ok then return false,text,info end
    local ok2,res=acceptAnalysis(packet,text)
    if not ok2 then return false,res end
    return true,"fresh",res
end

-- ---------- 2) Function Discovery (luat truoc, AI chi bo sung) ----------
local function mechItems(db,snap)
    return (db and db.analysis and db.analysis.mechanisms and db.analysis.mechanisms.items)
        or (snap and snap.mechanismAnalysis and snap.mechanismAnalysis.items) or {}
end
local function fstat(it,name) local f=it.fields and it.fields[name];return f and f.status end
local function shortId(kind,key) return kind..":"..hash(kind.."|"..tostring(key)):sub(1,8) end

function M.discover(V9,db,snap)
    local list={}
    local a=(V9 and V9.last) or {}
    local specOk=V9 and V9.spec and V9.spec.status=="ok"
    local passRules={}
    for _,r in ipairs((a.ruleValidation and a.ruleValidation.results) or {}) do
        if tostring(r.verdict):upper()=="PASS" then passRules[#passRules+1]=r end
    end
    local function ruleFor(system)
        local s=tostring(system):lower()
        for _,r in ipairs(passRules) do if tostring(r.id):lower():find(s,1,true) then return r end end
    end
    for _,it in ipairs(mechItems(db,snap)) do
        local ev=(it.fields and it.fields.Evidence and it.fields.Evidence.value) or {}
        local remotes={}
        local act=it.fields and it.fields.Action and it.fields.Action.value
        if fstat(it,"Action")=="Observed" and type(act)=="table" then
            for _,x in ipairs(act) do if type(x)=="table" and type(x.path)=="string" and #remotes<6 then remotes[#remotes+1]=x.path end end
        end
        local function strength()
            if (ev.observedRemotes or 0)>=3 and (ev.outcomesChanged or 0)>=1 then return "HYPOTHESIS_STRONG" end
            return "HYPOTHESIS"
        end
        local missing=(it.fields and it.fields.MissingData and it.fields.MissingData.value) or {}
        local function add(kind,label,needFields)
            local r=ruleFor(it.system)
            local status=(r and specOk) and "VERIFIED" or strength()
            if M.state.verified[shortId(kind,it.system)] then status="VERIFIED" end
            list[#list+1]={id=shortId(kind,it.system),kind=kind,system=it.system,label=label,status=status,source="rule",
                remotes=remotes,evidence={observedRemotes=ev.observedRemotes,outcomesChanged=ev.outcomesChanged,stateKeysLinked=ev.stateKeysLinked,scripts=ev.scripts},
                missing=needFields,verifiedBy=r and r.id or (M.state.verified[shortId(kind,it.system)] and "owner") or nil}
        end
        if fstat(it,"Action")=="Observed" and fstat(it,"Result")=="Observed" then
            add("action_outcome_check","Gọi lại hành động đã quan sát của '"..tostring(it.system).."' và đối chiếu kết quả",{})
        end
        if fstat(it,"StateAfter")=="Observed" then
            add("state_delta_monitor","Theo dõi thay đổi trạng thái của '"..tostring(it.system).."' sau hành động",{})
        end
        if fstat(it,"Failure")=="Observed" then
            add("failure_path_check","Kiểm tra đường lỗi/thất bại đã quan sát của '"..tostring(it.system).."'",{})
        end
        if #list==0 or list[#list].system~=it.system then
            -- he thong chua du bang chung: ghi muc INSUFFICIENT de sinh yeu cau playtest
            list[#list+1]={id=shortId("insufficient",it.system),kind="insufficient",system=it.system,
                label="'"..tostring(it.system).."' chưa đủ dữ liệu để tạo chức năng QA",status="INSUFFICIENT",source="rule",remotes=remotes,
                evidence={observedRemotes=ev.observedRemotes,outcomesChanged=ev.outcomesChanged},missing=missing}
        end
    end
    for _,r in ipairs((a.economy and a.economy.resources) or {}) do
        if (#(r.faucets or {})+#(r.sinks or {}))>0 then
            list[#list+1]={id=shortId("economy_balance_monitor",r.key),kind="economy_balance_monitor",system="economy:"..tostring(r.key),
                label="Giám sát nguồn thu/chi của tài nguyên '"..tostring(r.key).."'",status=(M.state.verified[shortId("economy_balance_monitor",r.key)] and "VERIFIED") or "HYPOTHESIS",
                source="rule",remotes={},evidence={faucets=#(r.faucets or {}),sinks=#(r.sinks or {})},missing={}}
        end
    end
    for _,r in ipairs(passRules) do
        list[#list+1]={id=shortId("rule_regression_check",r.id),kind="rule_regression_check",system="rule:"..tostring(r.id),
            label="Kiểm tra hồi quy cho rule đã PASS '"..tostring(r.id).."'",status=specOk and "VERIFIED" or "HYPOTHESIS",
            source="rule",remotes={},evidence={samples=r.samples},missing={},verifiedBy=r.id}
    end
    -- AI bo sung: chi them de xuat, luon HYPOTHESIS, khong tu nang len VERIFIED
    local lat=M.knowledge.latest
    if lat then
        for _,c in ipairs(lat.qaFunctionCandidates or {}) do
            list[#list+1]={id="ai:"..c.id,kind="ai_candidate",system=c.system,label=c.description,status="HYPOTHESIS",source="ai",remotes={},evidence={},missing=c.needs or {}}
        end
    end
    local deepNow=(V9 and V9.last and V9.last.deep) or RUM.Deep.last
    for _,e in ipairs(list) do e.confidence=RUM.Deep.entryConfidence(e,deepNow) end
    local counts={VERIFIED=0,HYPOTHESIS_STRONG=0,HYPOTHESIS=0,INSUFFICIENT=0}
    for _,e in ipairs(list) do counts[e.status]=(counts[e.status] or 0)+1 end
    M.catalog={builtAt=utc(),entries=list,counts=counts}
    return M.catalog
end
function M.markVerified(entryId,on)
    M.state.verified[entryId]=on and true or nil
    M.save()
end

-- ---------- 3) Missing Data -> Playtest Request co cau truc ----------
local FIELD_REQ=RUM.Unify.STAGE_REQ   -- dung chung voi bao cao thong nhat (khong khai bao lai)
function M.buildRequests(V9,db,snap)
    local out,seen={}, {}
    local function add(system,field,text,min,observe)
        local id="pt:"..hash(system.."|"..field):sub(1,8)
        if seen[id] then return end
        seen[id]=true
        out[#out+1]={id=id,system=system,field=field,instruction=text,minSamples=min,observe=observe or {},note="minSamples là ngưỡng thiết kế, chưa hiệu chỉnh"}
    end
    for _,it in ipairs(mechItems(db,snap)) do
        if (it.score or 0)>0 then
            local ev=(it.fields and it.fields.Evidence and it.fields.Evidence.value) or {}
            local remotes={}
            local act=it.fields and it.fields.Action and it.fields.Action.value
            if type(act)=="table" then for _,x in ipairs(act) do if type(x)=="table" and type(x.path)=="string" and #remotes<4 then remotes[#remotes+1]=x.path end end end
            for _,f in ipairs((it.fields and it.fields.MissingData and it.fields.MissingData.value) or {}) do
                local t=FIELD_REQ[f]
                if t then add(tostring(it.system),f,t[1],t[2],remotes) end
            end
        end
        if #out>=30 then break end
    end
    for _,m in ipairs((db and db.analysis and db.analysis.missing and db.analysis.missing.items) or (snap and snap.missingData and snap.missingData.items) or {}) do
        if m.code=="remotes_not_observed" then add("remotes","not_observed","Chơi các chức năng có Remote chưa quan sát (mở shop, nhận thưởng, nâng cấp...) khi REC đang bật",1,{}) end
        if m.code=="no_outgoing_hook" then add("hook","no_outgoing_hook","Executor thiếu hookmetamethod: không ghi được client→server; cần executor hỗ trợ trước khi playtest",0,{}) end
    end
    local lat=M.knowledge.latest
    if lat then for _,x in ipairs(lat.missingData or {}) do add("ai",x.id,x.request,1,{}) end end
    local dp=(V9 and V9.last and V9.last.deep) or RUM.Deep.last
    for _,r in ipairs(dp and dp.requests or {}) do add("coverage",r.field,r.instruction,r.minSamples or 3,r.observe) end
    -- khoang trong theo tung co che (bao cao thong nhat); cung khoa voi yeu cau o tren nen khong bi lap
    local uni=V9 and V9.last and V9.last.unified
    for _,m in ipairs(uni and uni.mechanisms or {}) do
        for _,q in ipairs(m.requests or {}) do add(tostring(q.system or m.system),tostring(q.field or q.code),q.instruction,q.minSamples or 3,q.observe) end
    end
    M.requests=out
    M.requestsAt=M.catalog and M.catalog.builtAt or "none"
    return out
end
function M.writeRequests()
    local lines={"# RUM V10 — YÊU CẦU PLAYTEST BỔ SUNG ("..utc()..")"}
    for i,r in ipairs(M.requests) do
        lines[#lines+1]=("%d. [%s/%s] %s (tối thiểu %d lần)"):format(i,r.system,r.field,r.instruction,r.minSamples)
        if #r.observe>0 then lines[#lines+1]="   Remote liên quan: "..table.concat(r.observe,"; ") end
    end
    if #M.requests==0 then lines[#lines+1]="(Không có yêu cầu bổ sung)" end
    local name="RUM_V10_PLAYTEST_REQUESTS_"..tostring(game.PlaceId)..".txt"
    local ok,err=writeText(name,redact(table.concat(lines,"\n")))
    return ok,ok and name or err
end

-- ---------- 4) Lint tinh + kiem tra bien dich (khong goi ham) ----------
local KW={}
for w in ("and break do else elseif end false for function if in local nil not or repeat return then true until while continue"):gmatch("%S+") do KW[w]=true end
local function lex(src)
    local toks={}
    local i,n,line=1,#src,1
    local function push(t,v) toks[#toks+1]={t=t,v=v,line=line} end
    local function countNl(seg) for _ in seg:gmatch("\n") do line=line+1 end end
    while i<=n do
        local c=src:sub(i,i)
        if c=="\n" then line=line+1;i=i+1
        elseif c:match("%s") then i=i+1
        elseif src:sub(i,i+1)=="--" then
            local lvl=src:match("^%-%-%[(=*)%[",i)
            if lvl then
                local close="]"..lvl.."]"
                local e=src:find(close,i,true)
                local seg
                if e then seg=src:sub(i,e+#close-1);i=e+#close else seg=src:sub(i);i=n+1 end
                countNl(seg)
            else
                local e=src:find("\n",i,true)
                if e then i=e else i=n+1 end
            end
        elseif c=='"' or c=="'" or c=="`" then
            local j=i+1
            while j<=n do
                local ch=src:sub(j,j)
                if ch=="\\" then j=j+2
                elseif ch==c or (ch=="\n" and c~="`") then break
                else j=j+1 end
            end
            local seg=src:sub(i+1,j-1)
            push("string",seg)
            if c=="`" then countNl(seg) end
            i=j+1
        elseif src:match("^%[=*%[",i) then
            local lvl=src:match("^%[(=*)%[",i)
            local close="]"..lvl.."]"
            local e=src:find(close,i,true)
            local seg
            if e then seg=src:sub(i,e+#close-1);i=e+#close else seg=src:sub(i);i=n+1 end
            push("string",seg)
            countNl(seg)
        elseif c:match("%d") or (c=="." and src:sub(i+1,i+1):match("%d")) then
            local num=src:match("^0[xX][%x_]+",i) or src:match("^%d[%w_]*%.?%d*",i) or src:match("^%.%d+",i) or c
            push("num",num);i=i+#num
        elseif c:match("[%a_]") then
            local id=src:match("^[%a_][%w_]*",i)
            push(KW[id] and "kw" or "id",id);i=i+#id
        else
            push("op",c);i=i+1
        end
    end
    return toks
end
local FORBID_ID={
    loadstring=1,getgenv=1,getrenv=1,getfenv=1,setfenv=1,hookfunction=1,hookmetamethod=1,newcclosure=1,getgc=1,
    getrawmetatable=1,setrawmetatable=1,setreadonly=1,decompile=1,writefile=1,readfile=1,appendfile=1,delfile=1,isfile=1,
    listfiles=1,request=1,http_request=1,syn=1,setclipboard=1,queue_on_teleport=1,HttpService=1,MarketplaceService=1,
    TeleportService=1,Kick=1,HttpGet=1,
}
local WARN_ID={fireclickdetector=1,fireproximityprompt=1,firesignal=1,getconnections=1,checkcaller=1}
local EXPR_PREV_OP="=(,{[+-*/%^<>~."
local EXPR_PREV_KW={["return"]=true,["and"]=true,["or"]=true,["not"]=true}
function M.lint(src,whitelist)
    local f={}
    local function add(sev,rule,line,msg) f[#f+1]={severity=sev,rule=rule,line=line,message=msg} end
    if type(src)~="string" or #src==0 then add("error","empty",0,"Source rỗng");return f end
    if #src>60000 then add("error","too_large",0,"Source vượt 60KB") end
    local toks=lex(src)
    local depth,pendingDo,ifExpr=0,false,false
    local hasReturn0,hasWait,whileTrue=false,false,false
    local remoteCalls,remoteLit=false,false
    local wl={}
    for _,p in ipairs(whitelist or {}) do wl[#wl+1]=tostring(p):lower();local last=tostring(p):match("([^%.]+)$");if last then wl[#wl+1]=last:lower() end end
    for i,t in ipairs(toks) do
        local prev=toks[i-1]
        if t.t=="kw" then
            local v=t.v
            if v=="function" or v=="repeat" then depth=depth+1
            elseif v=="if" then
                local isExpr=prev and ((prev.t=="op" and EXPR_PREV_OP:find(prev.v,1,true)) or (prev.t=="kw" and EXPR_PREV_KW[prev.v]))
                if isExpr then ifExpr=true else depth=depth+1 end
            elseif v=="while" or v=="for" then
                depth=depth+1;pendingDo=true
                if v=="while" and toks[i+1] and toks[i+1].v=="true" and toks[i+2] and toks[i+2].v=="do" then whileTrue=true end
            elseif v=="do" then
                if pendingDo then pendingDo=false else depth=depth+1 end
            elseif v=="end" or v=="until" then
                depth=depth-1
                if depth<0 then add("error","unbalanced_end",t.line,"'"..v.."' thừa");depth=0 end
            elseif v=="return" and depth==0 then hasReturn0=true end
        elseif t.t=="id" then
            if FORBID_ID[t.v] then add("error","forbidden_api",t.line,"Cấm dùng '"..t.v.."' trong mã QA sinh ra")
            elseif WARN_ID[t.v] then add("warning","sensitive_api",t.line,"'"..t.v.."' cần được người duyệt xác nhận") end
            if t.v=="wait" or t.v=="task" then hasWait=true end
            if t.v=="FireServer" or t.v=="InvokeServer" then remoteCalls=true end
            if t.v=="Instance" and toks[i+1] and toks[i+1].v=="." and toks[i+2] and toks[i+2].v=="new" and toks[i+4] and toks[i+4].t=="string" then
                local cls=toks[i+4].v
                if cls=="Script" or cls=="LocalScript" or cls=="ModuleScript" or cls=="ScreenGui" then add("error","forbidden_instance",t.line,"Không tạo "..cls.." (UI/script) trong mã QA") end
            end
        elseif t.t=="string" then
            local s=t.v
            if s:find("https?://") then add("error","external_url",t.line,"Không được chứa URL ngoài") end
            if redact(s)~=s then add("error","secret_in_source",t.line,"Chuỗi giống API key") end
            if s:find("RUM_V10_keys",1,true) then add("error","key_file_access",t.line,"Không được đọc file key") end
            local low=s:lower()
            for _,w in ipairs(wl) do if #w>=3 and low:find(w,1,true) then remoteLit=true;break end end
        end
    end
    if depth~=0 then add(ifExpr and "warning" or "error","unbalanced_blocks",0,"Số khối function/if/for/while/do không cân bằng (còn "..depth..")"..(ifExpr and "; có if-expression nên có thể sai số" or "")) end
    if not hasReturn0 then add("error","no_module_return",0,"File phải kết thúc bằng 'return' một bảng module") end
    if whileTrue and not hasWait then add("error","busy_loop",0,"'while true do' không có task.wait/wait") end
    if remoteCalls then
        if #wl==0 then add("error","remote_not_allowed",0,"Có FireServer/InvokeServer nhưng không có Remote nào được phép (chưa quan sát)")
        elseif not remoteLit then add("error","remote_not_whitelisted",0,"Gọi Remote nhưng không khớp danh sách Remote đã quan sát")
        else add("warning","remote_check",0,"Có gọi Remote: người duyệt cần kiểm tra đúng tên và tham số") end
    end
    return f
end
function M.hasErrors(findings) for _,x in ipairs(findings or {}) do if x.severity=="error" then return true end end return false end
function M.compileCheck(src)
    local ls=loadstring
    if type(ls)~="function" then return nil,"compile_unavailable" end
    local ok,fn,err=pcall(ls,src,"=RUM_CAND")
    if not ok then return false,tostring(fn) end
    if type(fn)~="function" then return false,tostring(err or fn) end
    return true   -- CHI bien dich, khong bao gio goi fn
end

-- ---------- 5) Function Factory (AI 02) ----------
local SYS_DEV=[[You are AI-02 DEVELOPER in the RUM QA pipeline. Write Luau QA modules for an AUTHORIZED Roblox project, based ONLY on the VERIFIED entries given.
Hard constraints:
- Each file is a ModuleScript-style chunk that ends with: return {Name=str, Run=function(ctx) ... return {pass=bool, details=table} end}
- Use only Players, ReplicatedStorage, RunService, CollectionService, Workspace. No HttpService, no network, no files, no loadstring/getgenv/hook*/decompile, no teleport/purchase APIs, no UI creation, no Script instances.
- Call a RemoteEvent/RemoteFunction ONLY if its path is listed in entry.remotes, with argument shapes exactly as observed (observedArgShapes gives argument count, types and numeric ranges per position). If remotes is empty, call none.
- Assert only on state keys/values that appear in the entry evidence; never invent paths, values or formulas.
- Wrap risky calls in pcall; every loop must yield with task.wait; keep each file under 200 lines.
A "context" object gives only the RUM mechanisms related to this task, verified memory and "lessons" (recurring mistakes to avoid). Never rely on anything outside the given evidence.
Output format, nothing else except an optional notes block:
=== FILE: <name>.lua ===
<source>
=== END FILE ===
=== NOTES ===
<short Vietnamese notes>
=== END NOTES ===]]
local SYS_REVIEW=[[You are AI-03 REVIEWER. Review the Luau source against the entry specification and constraints. Do not rewrite code. Static lint findings are provided; do not repeat them unless relevant.
Cross-check every FireServer/InvokeServer call against observedShapes (argument count, types and numeric ranges seen in real play) and report each mismatch as a medium issue; use high only for a definite error. Output ONLY JSON: {"verdict":"PASS"|"FAIL","issues":[{"severity":"high"|"medium"|"low","line":int|null,"message":str}]}
Write messages in Vietnamese. FAIL if there is any high severity issue. A "context" object holds the RUM evidence for the related mechanisms and "sandbox" holds the simulated-run result: flag any claim in the source that the context does not support.]]

local function parseFiles(text)
    local files={}
    for name,body in tostring(text):gmatch("=== FILE:%s*([%w_%-]+%.lua)%s*===\r?\n(.-)\r?\n=== END FILE ===") do
        if not files[name] and count(files)<6 then files[name]=body end
    end
    return files
end
local function whitelistOf(entries)
    local out,seen={}, {}
    for _,e in ipairs(entries) do for _,p in ipairs(e.remotes or {}) do if not seen[p] then seen[p]=true;out[#out+1]=p end end end
    return out
end
local function eligible()
    local out={}
    for _,e in ipairs((M.catalog and M.catalog.entries) or {}) do
        if e.status=="VERIFIED" or (M.config.allowHypothesisStrong and e.status=="HYPOTHESIS_STRONG") then
            if e.kind~="ai_candidate" and e.kind~="insufficient" then out[#out+1]=e end
        end
    end
    -- uu tien muc co bang chung manh hon (diem tin cay) de Developer lay 5 muc tot nhat truoc
    table.sort(out,function(a,b)
        local sa,sb=(a.confidence and a.confidence.score) or 0,(b.confidence and b.confidence.score) or 0
        if sa~=sb then return sa>sb end
        return tostring(a.id)<tostring(b.id)
    end)
    return out
end
M.eligible=eligible

local function storeCandidate(name,source,entryIds,round)
    M.state.candidates[name]={source=source,hash=hash(source),entryIds=entryIds,round=round or 0,status="NEW",findings={},createdAt=utc()}
    writeText("RUM_V10_CAND_"..name,redact(source))
end

function M.runDeveloper()
    local okA,owner=M.authorized()
    if not okA then return false,"not_authorized",owner end
    M.avoid=M.avoid or {};M.avoid.developer=nil
    local task=M.nextTask()
    if not task then
        if #M.eligible()==0 then return false,"no_verified_entries" end
        return true,"cached",{}      -- moi nhiem vu da co ung vien (hoac dang cho phu thuoc)
    end
    local byId={}
    for _,e in ipairs(M.eligible()) do byId[e.id]=e end
    local pick,ids={}, {}
    for _,id in ipairs(task.entryIds) do
        local e=byId[id]
        if e then pick[#pick+1]={id=e.id,kind=e.kind,system=e.system,label=e.label,remotes=e.remotes,evidence=e.evidence,verifiedBy=e.verifiedBy};ids[#ids+1]=e.id end
    end
    if #pick==0 then return false,"no_verified_entries" end
    local inputHash=hash(stable(pick))
    local prior=M.knowledge.develop[inputHash]
    if prior then
        local allThere=true
        for _,nm in ipairs(prior.files or {}) do if not M.state.candidates[nm] then allThere=false end end
        if allThere then
            for _,nm in ipairs(prior.files or {}) do M.state.candidates[nm].taskId=task.id end
            return true,"cached",prior.files
        end
    end
    local remoteText={}
    for _,p in ipairs(pick) do for _,r in ipairs(p.remotes or {}) do remoteText[#remoteText+1]=tostring(r) end end
    local observed=RUM.Deep.shapesForSource(table.concat(remoteText," "),RUM.Deep.last and RUM.Deep.last.argShapes)
    local ctx=M.contextFor("developer",{systems={task.system},remotes=task.remotes})
    local f=M.complexityOf(ctx);f.entries=#pick
    local rz=M.reasoning("developer",f)
    local user=slimEnc({task={id=task.id,system=task.system,dependsOn=task.deps},entries=pick,observedArgShapes=observed,context=ctx})
    if not user then return false,"encode_error" end
    local ok,text,info=M.ask("developer",SYS_DEV,user,"develop",task.id,rz)
    if not ok then return false,text,info end
    local files=parseFiles(text)
    if count(files)==0 then return false,"no_files_in_reply" end
    local names={}
    for name,src in pairs(files) do storeCandidate(name,src,ids,0);M.state.candidates[name].taskId=task.id;names[#names+1]=name end
    table.sort(names)
    M.knowledge.develop[inputHash]={files=names,at=utc()}
    M.save()
    return true,"fresh",names
end

-- ---------- 6) Testing + Reviewer + sua loi ----------
function M.testCandidates()
    local results={}
    for name,c in pairs(M.state.candidates) do
        if c.status=="NEW" or c.status=="FIXED" then
            local entries={}
            for _,e in ipairs((M.catalog and M.catalog.entries) or {}) do for _,id in ipairs(c.entryIds or {}) do if e.id==id then entries[#entries+1]=e end end end
            local f=M.lint(c.source,whitelistOf(entries))
            for _,x in ipairs(RUM.Deep.checkCode(c.source,RUM.Deep.last and RUM.Deep.last.argShapes)) do f[#f+1]=x end   -- doi chieu hinh dang tham so da quan sat (canh bao, khong chan)
            local okC,errC=M.compileCheck(c.source)
            c.findings=f
            c.compile=okC==nil and "unavailable" or (okC and "ok" or "error")
            if okC==false then f[#f+1]={severity="error",rule="compile",line=0,message=clip(errC,200)} end
            for _,x in ipairs(M.guardCode(c.source,entries)) do f[#f+1]=x end      -- Evidence Guard cho source
            c.sandbox=nil
            if not M.hasErrors(f) then                                             -- QA Sandbox (gia lap, khong cham game that)
                local okS,sb=pcall(M.sandbox,c.source,whitelistOf(entries),RUM.Deep.last and RUM.Deep.last.argShapes)
                c.sandbox=okS and sb or {status="UNAVAILABLE",notes={"sandbox_error"},violations={}}
                if c.sandbox.status=="FAIL" then
                    for _,v in ipairs(c.sandbox.violations) do f[#f+1]={severity="error",rule="sandbox",line=0,message=tostring(v.code)..": "..clip(v.detail,160)} end
                elseif c.sandbox.vacuous then f[#f+1]={severity="warning",rule="sandbox",line=0,message="PASS rỗng: không gọi remote nào dù entry có remote."} end
            end
            if c.prevRules then                                                     -- Error Learning: bai hoc nao da duoc sua
                local now={}
                for _,x in ipairs(f) do if x.severity=="error" then now[x.rule]=true end end
                for rule in pairs(c.prevRules) do if not now[rule] then M.lessonResolved(rule) end end
                c.prevRules=nil
            end
            if M.hasErrors(f) then c.status="STATIC_FAIL" else c.status="STATIC_PASS" end
            M.learn(c)
            results[#results+1]={name=name,status=c.status,findings=#f}
        end
    end
    M.save()
    return results
end
-- ap dung ket qua review (dung chung cho goi API va handoff)
local function applyReview(c,d)
    if type(d)~="table" or (d.verdict~="PASS" and d.verdict~="FAIL") then return false,"invalid_format" end
    local issues,dropped={}, 0
    local nlines=select(2,tostring(c.source):gsub("\n",""))+1
    for _,x in ipairs(type(d.issues)=="table" and d.issues or {}) do
        if type(x)=="table" and type(x.message)=="string" and #issues<12 then
            local ln=tonumber(x.line)
            if ln and (ln>nlines or ln<0) then dropped=dropped+1      -- Cross-Review: Reviewer nhac dong khong ton tai => bo
            else issues[#issues+1]={severity=(x.severity=="high" or x.severity=="medium") and x.severity or "low",line=ln,message=clip(x.message,300)} end
        end
    end
    local verdict=d.verdict
    local overruled
    if verdict=="PASS" then
        for _,x in ipairs(c.findings or {}) do if x.severity=="error" and x.rule~="reviewer" and x.rule~="cross_review" then overruled=true end end
        if overruled then verdict="FAIL";issues[#issues+1]={severity="high",line=0,message="Reviewer báo PASS nhưng kiểm tra tĩnh còn lỗi: RUM ghi đè."} end
    end
    d={verdict=verdict,issues=d.issues}
    local res={verdict=verdict,issues=issues,droppedIssues=dropped>0 and dropped or nil,overruled=overruled}
    M.knowledge.review[c.hash]=res
    c.review=res
    for _,x in ipairs(issues) do c.findings[#c.findings+1]={severity=x.severity=="high" and "error" or "warning",rule="reviewer",line=x.line or 0,message=x.message} end
    if verdict=="FAIL" then c.status="STATIC_FAIL" end
    M.crossReview(c)
    M.learn(c)
    return true,res
end
function M.runReviewer(name)
    local c=M.state.candidates[name]
    if not c then return false,"no_candidate" end
    if M.knowledge.review[c.hash] then c.review=M.knowledge.review[c.hash];return true,"cached",c.review end
    local entries,systems,remotes={}, {}, {}
    for _,e in ipairs((M.catalog and M.catalog.entries) or {}) do for _,id in ipairs(c.entryIds or {}) do if e.id==id then
        entries[#entries+1]={id=e.id,kind=e.kind,label=e.label,remotes=e.remotes,evidence=e.evidence}
        systems[#systems+1]=e.system
        for _,r in ipairs(e.remotes or {}) do remotes[#remotes+1]=r end
    end end end
    local rctx=M.contextFor("reviewer",{systems=systems,remotes=remotes})
    local rf=M.complexityOf(rctx);rf.entries=#entries;rf.retries=c.round or 0;rf.lines=select(2,c.source:gsub("\n",""))+1
    local rz=M.reasoning("reviewer",rf)
    local fl={}
    for _,x in ipairs(c.findings or {}) do fl[#fl+1]={severity=x.severity,rule=x.rule,line=x.line,message=x.message} end
    local user=slimEnc({entries=entries,staticFindings=fl,source=c.source,observedShapes=RUM.Deep.shapesForSource(c.source,RUM.Deep.last and RUM.Deep.last.argShapes),context=rctx,sandbox=c.sandbox and {status=c.sandbox.status,violations=c.sandbox.violations,notes=c.sandbox.notes} or nil})
    if not user then return false,"encode_error" end
    local ok,text,info=M.ask("reviewer",SYS_REVIEW,user,"review",name,rz)
    if not ok then return false,text,info end
    local okR,res=applyReview(c,extractJson(text))
    if not okR then return false,res end
    M.save()
    return true,"fresh",res
end
function M.runFix(name)
    local c=M.state.candidates[name]
    if not c then return false,"no_candidate" end
    local okA=M.authorized()
    if not okA then return false,"not_authorized" end
    if (c.round or 0)>=M.config.maxFixRounds then c.status="NEEDS_HUMAN";M.save();return false,"max_fix_rounds" end
    local fl,rules={}, {}
    for _,x in ipairs(c.findings or {}) do if x.severity=="error" then fl[#fl+1]={line=x.line,rule=x.rule,message=x.message};rules[x.rule]=true end end
    if c.runtime and c.runtime.pass==false then fl[#fl+1]={line=0,rule="runtime",message=clip(c.runtime.note or "chạy lỗi",300)};rules.runtime=true end
    -- Smart Retry: nho cac phuong an da that bai cho DUNG loi nay
    local sig=M.attemptSig(name,c.findings)
    local fails=(M.state.attempts[sig] and M.state.attempts[sig].fails) or 0
    local systems,remotes={}, {}
    for _,e in ipairs((M.catalog and M.catalog.entries) or {}) do for _,id in ipairs(c.entryIds or {}) do if e.id==id then
        systems[#systems+1]=e.system
        for _,r in ipairs(e.remotes or {}) do remotes[#remotes+1]=r end
    end end end
    local ctx=M.contextFor("developer",{systems=systems,remotes=remotes})
    local f=M.complexityOf(ctx);f.entries=#(c.entryIds or {});f.retries=fails;f.lines=select(2,c.source:gsub("\n",""))+1
    local rz=M.reasoning("developer",f)
    if fails>=2 then M.avoid=M.avoid or {};M.avoid.developer=M.lastProvider.developer end
    local user=slimEnc({fixFile=name,findings=fl,source=c.source,context=ctx,
        failedBefore=fails>0 and {attempts=fails,note="Các phương án trước chưa sửa được lỗi này: không lặp lại cách cũ, hãy đổi hướng."} or nil})
    if not user then return false,"encode_error" end
    local ok,text,info=M.ask("developer",SYS_DEV.."\nTask: FIX only the listed findings in the given file; return the same file name.",user,"fix",nil,rz)
    if not ok then return false,text,info end
    local files=parseFiles(text)
    local src=files[name] or select(2,next(files))
    if not src then return false,"no_files_in_reply" end
    local newHash=hash(src)
    M.recordFailure(sig,c.hash)                       -- ban hien tai khong sua duoc loi nay
    if M.wasFailed(sig,newHash) then                  -- AI tra lai dung phuong an da that bai
        c.round=(c.round or 0)+1
        M.save()
        return false,"repeated_failed_solution"
    end
    c.prevRules=rules
    c.source=src;c.hash=newHash;c.round=(c.round or 0)+1;c.status="FIXED";c.runtime=nil;c.review=nil;c.sandbox=nil
    writeText("RUM_V10_CAND_"..name,redact(src))
    M.save()
    return true,"fixed"
end
function M.resetCandidates() M.state.candidates={};M.save() end
function M.confirmRuntime(name,pass,note)
    local c=M.state.candidates[name]
    if not c then return false,"no_candidate" end
    if c.status~="STATIC_PASS" and c.status~="PASS" and c.status~="RUNTIME_FAIL" then return false,"not_static_pass" end
    if pass then
        local g=M.qualityGate(name)      -- Quality Gate: moi dieu kien tru xac nhan runtime phai dat truoc khi nguoi bam PASS
        for _,x in ipairs(g.checks) do if not x.ok and x.id~="runtime_confirmed" then return false,"quality_gate_failed:"..x.id end end
    end
    c.runtime={pass=pass and true or false,note=clip(note,300),at=utc()}
    c.status=pass and "PASS" or "RUNTIME_FAIL"
    M.save()
    return true
end

-- ---------- 7) Export (khong UI, khong key) ----------
function M.export(name)
    local c=M.state.candidates[name]
    if not c or c.status~="PASS" then return false,"not_accepted" end
    local okA,owner=M.authorized()
    if not okA then return false,"not_authorized" end
    local gate=M.qualityGate(name)
    for _,x in ipairs(gate.checks) do if not x.ok then return false,"quality_gate_failed:"..x.id end end
    local f=M.lint(c.source,{})
    local hasHard=false
    for _,x in ipairs(f) do if x.severity=="error" and x.rule~="remote_not_allowed" and x.rule~="remote_not_whitelisted" then hasHard=true end end
    if hasHard then return false,"lint_failed_at_export" end
    if redact(c.source)~=c.source then return false,"secret_detected" end
    if c.source:find("RUM_V10",1,true) then return false,"internal_reference" end
    M.state.version=M.state.version+1
    local base=name:gsub("%.lua$","")
    local out=("RUM_QA_%s_%s_v%d.lua"):format(base,tostring(game.PlaceId),M.state.version)
    local header=("-- RUM QA export | place %s | owner %s | v%d | %s\n-- sourceHash %s | khong UI | khong API key | nghiem thu: static + runtime do nguoi kiem thu xac nhan\n"):format(tostring(game.PlaceId),owner,M.state.version,utc(),c.hash)
    local ok,err=writeText(out,header..c.source)
    if not ok then M.state.version=M.state.version-1;return false,tostring(err) end
    local manifest={file=out,placeId=game.PlaceId,owner=owner,version=M.state.version,exportedAt=utc(),sourceHash=c.hash,entryIds=c.entryIds,
        lint="pass",compile=c.compile,sandbox=c.sandbox and c.sandbox.status or nil,qualityGate=(function() local l={} for _,x in ipairs(gate.checks) do l[x.id]=x.ok end return l end)(),runtimeConfirmed=c.runtime,fixRounds=c.round,rumVersion=M.VERSION}
    writeText(out:gsub("%.lua$",".manifest.json"),redact(jenc(manifest) or "{}"))
    M.state.exports[#M.state.exports+1]={file=out,at=utc()}
    M.save()
    return true,out
end

-- ---------- 8) Orchestrator ----------
M.STEPS={"scan1","playtest","scan2","analysis","discovery","missing","factory","testing","export"}
M.STEP_LABEL={scan1="Scan lần 1",playtest="Record Playtest",scan2="Scan lần 2",analysis="AI Analysis",discovery="Function Discovery",missing="Missing Data",factory="Function Factory",testing="Testing",export="Export"}
local function playtestEvents(db) return (db and db.playtest and db.playtest.totalEvents) or 0 end
-- Mark the completed recording at the event boundary, never at UI refresh.
function M.notePlaytestStop(totalEvents,addedEvents)
    M.state.flow=M.state.flow or {}
    local flow=M.state.flow
    local scans=tonumber(M.state.scansSeen) or 0
    local total=tonumber(totalEvents) or 0
    local added=tonumber(addedEvents) or 0
    if scans<1 or added<=0 or total<M.config.minPlaytestEvents or flow.rec then return false end
    flow.scan1=flow.scan1 or utc()
    flow.rec=utc()
    flow.scansAtRec=scans
    return true
end
-- ctx={V9=,db=,snap=,scans=}
function M.evaluate(ctx)
    local V9,db,snap=ctx.V9,ctx.db,ctx.snap
    M.state.flow=M.state.flow or {}
    local flow=M.state.flow
    M.state.scansSeen=math.max(M.state.scansSeen or 0,ctx.scans or 0)
    local s={}
    local function set(k,st,note) s[k]={status=st,note=note or ""} end
    local pe=playtestEvents(db)
    -- Scan 1 -> Record -> Scan 2: moi buoc chi tinh khi buoc truoc da xong (Scan 2 phai la lan quet SAU khi Record dat nguong)
    if M.state.scansSeen>=1 and not flow.scan1 then flow.scan1=utc() end
    -- REC is marked only by playtest:stop; reading old data cannot invent its order.
    if flow.rec and not flow.scan2 and M.state.scansSeen>(flow.scansAtRec or 0) then flow.scan2=utc() end
    local strict=RUM.Config.ns.policy.strictFlow
    set("scan1",flow.scan1 and "done" or "todo",flow.scan1 and "" or "Bấm SCAN")
    set("playtest",flow.rec and "done" or "todo",pe.." sự kiện (cần ≥"..M.config.minPlaytestEvents..")")
    set("scan2",flow.scan2 and "done" or "todo",flow.scan2 and "" or "Quét lại sau khi chơi")
    local upToDate,pk=false,nil
    if V9 and V9.last then upToDate,pk=M.analysisUpToDate(V9,db,snap) end
    if upToDate then set("analysis","done","đã có kiến thức, không phân tích lại")
    elseif M.state.aiPending and M.state.aiPending.kind=="analyze" then set("analysis","waiting_ai",tostring(M.state.aiPending.reason))
    elseif M.pendingJob and M.pendingJob.kind=="analyze" then set("analysis","waiting_reply","dán phản hồi vào "..M.pendingJob.reply)
    elseif M.state.scansSeen<1 then set("analysis","blocked","cần dữ liệu")
    elseif strict and not flow.scan2 then set("analysis","blocked","cần Scan 1 → Record → Scan 2")
    else set("analysis","ready",type(pk)=="table" and (pk.changedCount.." mục thay đổi") or "") end
    set("discovery",M.catalog and "done" or "ready",M.catalog and (M.catalog.counts.VERIFIED.." VERIFIED") or "")
    local nreq=#M.requests
    if not M.catalog then set("missing","blocked","cần Function Discovery")
    elseif M.requestsAt~=M.catalog.builtAt then set("missing","ready","")
    else set("missing",nreq==0 and "done" or "action_needed",nreq.." yêu cầu playtest") end
    local okA=M.authorized()
    local nElig=#eligible()
    local nc=count(M.state.candidates)
    local nextT=(okA and nElig>0) and M.nextTask() or nil
    if nextT then
        local ps=M.planSummary()
        set("factory","ready",ps.pending.." nhiệm vụ chờ · "..ps.developed.." đã viết · "..ps.passed.." PASS")
    elseif nc>0 then set("factory","done",nc.." file")
    elseif not okA then set("factory","blocked","chưa cấp quyền (RUM_V10_authorized.json)")
    elseif nElig==0 then set("factory","blocked","chưa có mục VERIFIED")
    else set("factory","blocked","nhiệm vụ đang chờ phụ thuộc") end
    local pass,fail,wait=0,0,0
    for _,c in pairs(M.state.candidates) do
        if c.status=="PASS" then pass=pass+1 elseif c.status=="STATIC_PASS" then wait=wait+1 elseif c.status=="NEEDS_HUMAN" then fail=fail+1
        elseif c.status=="NEW" or c.status=="FIXED" or c.status=="STATIC_FAIL" or c.status=="RUNTIME_FAIL" then wait=wait+1 end
    end
    if nc==0 then set("testing","blocked","chưa có source")
    elseif pass==nc then set("testing","done",pass.." PASS")
    elseif fail>0 then set("testing","action_needed",fail.." cần người xử lý")
    else set("testing","ready",pass.." PASS / "..wait.." đang chờ") end
    set("export",pass>0 and "ready" or "blocked",pass>0 and (pass.." file đã nghiệm thu") or "")
    if #M.state.exports>0 and pass>0 then s.export.note=s.export.note.." | đã xuất "..#M.state.exports end
    return s
end

-- hang doi uu tien cho tac vu AI tren file ung vien: sua loi (it vong sua truoc) > review (muc co diem tin cay cao truoc) > con lai
function M.priorityQueue()
    local list={}
    for name,c in pairs(M.state.candidates) do
        local p=0
        if c.status=="STATIC_FAIL" or c.status=="RUNTIME_FAIL" then p=1000-(c.round or 0)*100
        elseif c.status=="STATIC_PASS" and not c.review then
            p=500
            local best=0
            for _,e in ipairs((M.catalog and M.catalog.entries) or {}) do
                for _,id in ipairs(c.entryIds or {}) do
                    if e.id==id and e.confidence and e.confidence.score>best then best=e.confidence.score end
                end
            end
            p=p+best
        end
        list[#list+1]={name=name,c=c,priority=p}
    end
    table.sort(list,function(a,b) if a.priority~=b.priority then return a.priority>b.priority end return a.name<b.name end)
    return list
end

-- chay buoc khai thac tiep theo co the tu dong. Tra (ok,message,kind)
function M.runNext(ctx)
    local V9,db,snap=ctx.V9,ctx.db,ctx.snap
    local ev=M.evaluate(ctx)
    for _,k in ipairs(M.STEPS) do
        local st=ev[k].status
        if k=="scan1" and st=="todo" then return false,"Cần SCAN lần 1 (thao tác tay).","manual" end
        if k=="playtest" and st=="todo" then return false,"Cần Record Playtest: bấm ● REC và chơi bình thường. "..ev[k].note,"manual" end
        if k=="scan2" and st=="todo" then return false,"Cần SCAN lần 2 sau playtest.","manual" end
        if k=="analysis" and (st=="ready" or st=="waiting_ai") then
            if not (V9 and V9.last) then
                if V9 and V9.analyzeAll then
                    local okA,errA=pcall(V9.analyzeAll,db,snap,ctx.yield)
                    RUM.Metrics.note("rum")
                    if not okA then return false,"V9 phân tích lỗi: "..tostring(errA),"error" end
                else return false,"Thiếu V9.","error" end
            end
            local ok,res,extra=M.runAnalyst(V9,db,snap)
            if ok then M.save();return true,"Analyst: "..tostring(res),"ai" end
            if res=="handoff" then return false,"Handoff: dán packet "..tostring(extra.packet).." vào AI, lưu trả lời vào "..tostring(extra.reply).." rồi bấm NHẬN PHẢN HỒI.","handoff" end
            if res=="ai_pending" or res=="budget_exceeded" or res=="call_cap" then return false,"AI tạm hết hạn mức/không khả dụng ("..tostring(res).."). Đã lưu tiến độ; Scanner vẫn chạy.","pending" end
            return false,"Analyst: "..tostring(res),"error"
        end
        if k=="analysis" and st=="blocked" then return false,"Analysis chặn: "..ev[k].note,"blocked" end
        if k=="analysis" and st=="waiting_reply" then return false,"Đang chờ phản hồi handoff: "..ev[k].note,"handoff" end
        if k=="discovery" and st=="ready" then
            M.discover(V9,db,snap);RUM.Metrics.note("rum");M.save();return true,"Đã liệt kê chức năng QA ("..M.catalog.counts.VERIFIED.." VERIFIED).","algo"
        end
        if k=="missing" and (st=="ready" or st=="action_needed") then
            M.buildRequests(V9,db,snap)
            RUM.Metrics.note("rum")
            local ok,name=M.writeRequests()
            if #M.requests>0 and #eligible()==0 then
                return false,#M.requests.." yêu cầu playtest bổ sung"..(ok and (" (đã ghi "..name..")") or "")..". Chơi theo yêu cầu rồi quét lại.","manual"
            end
        end
        if k=="factory" and st=="ready" then
            local ok,res,extra=M.runDeveloper()
            if ok then return true,"Developer: "..tostring(res),"ai" end
            if res=="handoff" then return false,"Handoff: dán packet "..tostring(extra.packet).." vào AI Developer, lưu trả lời vào "..tostring(extra.reply),"handoff" end
            if res=="ai_pending" or res=="budget_exceeded" or res=="call_cap" then return false,"AI tạm không khả dụng ("..tostring(res).."). Đã lưu tiến độ.","pending" end
            return false,"Developer: "..tostring(res),"error"
        end
        if k=="factory" and st=="blocked" then return false,"Function Factory chặn: "..ev[k].note,"blocked" end
        if k=="testing" and st=="ready" then
            local r=M.testCandidates()
            RUM.Metrics.note("rum",math.max(1,#r))
            if M.config.mode~="handoff" then
                for _,pq in ipairs(M.priorityQueue()) do local name,c=pq.name,pq.c
                    if c.status=="STATIC_PASS" and not c.review and RUM.Metrics.aiAllowed(true) then pcall(M.runReviewer,name) end
                end
            end
            if M.config.mode=="handoff" and not M.pendingJob then
                for _,pq in ipairs(M.priorityQueue()) do local name,c=pq.name,pq.c
                    if c.status=="STATIC_PASS" and not c.review and RUM.Metrics.aiAllowed(true) then
                        local okH,resH,extraH=M.runReviewer(name)
                        if not okH and resH=="handoff" then return false,"Handoff Reviewer: dán packet "..tostring(extraH.packet).." vào AI Reviewer, lưu trả lời vào "..tostring(extraH.reply),"handoff" end
                        break
                    end
                end
            end
            local fixedAny=false
            for _,pq in ipairs(M.priorityQueue()) do local name,c=pq.name,pq.c
                if (c.status=="STATIC_FAIL" or c.status=="RUNTIME_FAIL") and (c.round or 0)<M.config.maxFixRounds then
                    local ok,res,extra=M.runFix(name)
                    if ok then fixedAny=true end
                    if not ok and (res=="handoff" or res=="ai_pending") then return false,"Sửa lỗi "..name..": "..tostring(res),res end
                end
            end
            if #r>0 or fixedAny then return true,"Đã kiểm thử/sửa tĩnh. Bấm CHẠY BƯỚC TIẾP để kiểm tra lại.","algo" end
            return false,"Chạy file RUM_V10_CAND_*.lua trong game rồi bấm PASS/FAIL cho từng file ở thẻ SOURCE ỨNG VIÊN.","manual"
        end
        if k=="testing" and st=="action_needed" then return false,"Có file cần người xử lý (đã hết vòng sửa tự động).","blocked" end
        if k=="export" then
            if st=="ready" then return true,"Đủ điều kiện xuất: bấm XUẤT LUA ở thẻ SOURCE ỨNG VIÊN.","done" end
            return false,"Chưa có file nghiệm thu: chạy file ứng viên trong game rồi bấm PASS.","manual"
        end
    end
    return true,"Quy trình đã hoàn tất.","done"
end

-- nhan phan hoi handoff tu file
function M.ingestReply(ctx)
    local job=M.pendingJob
    if not job then return false,"no_pending_job" end
    local text=readText(job.reply)
    if not text or #(text:gsub("%s","")) == 0 then return false,"reply_empty",job.reply end
    local use=M.usage[job.role]
    use.bytes=use.bytes+#text;use.calls=use.calls+1
    RUM.Metrics.note("ai")
    RUM.Metrics.noteTokens(nil,#text)
    local ok,msg
    if job.kind=="analyze" then
        local packet=M.pendingPacket or M.buildAnalystPacket(ctx.V9,ctx.db,ctx.snap)
        if not packet then return false,"need_v9_analysis" end
        ok,msg=acceptAnalysis(packet,text)
        if ok then msg="analysis_saved" end
    elseif job.kind=="develop" or job.kind=="fix" then
        local files=parseFiles(text)
        if count(files)==0 then return false,"no_files_in_reply" end
        local ids={}
        for i,e in ipairs(eligible()) do if i<=5 then ids[#ids+1]=e.id end end
        for name,src in pairs(files) do
            local old=M.state.candidates[name]
            storeCandidate(name,src,(old and old.entryIds) or ids,old and (old.round or 0)+(job.kind=="fix" and 1 or 0) or 0)
            if job.kind=="fix" then M.state.candidates[name].status="FIXED" end
        end
        ok,msg=true,"candidates_saved"
    elseif job.kind=="review" then
        local c=M.state.candidates[tostring(job.meta or "")]
        if not c then return false,"review_target_missing" end
        ok,msg=applyReview(c,extractJson(text))
        if ok then msg="review_saved" end
    end
    if ok then M.pendingJob=nil;writeText(job.reply,"");M.save() end
    return ok,msg
end

-- tom tat cho UI
function M.summary(ctx)
    local ev=M.evaluate(ctx)
    local steps={}
    for _,k in ipairs(M.STEPS) do steps[#steps+1]={key=k,label=M.STEP_LABEL[k],status=ev[k].status,note=ev[k].note} end
    local ua={}
    for r,u in pairs(M.usage) do ua[r]={bytes=u.bytes,cap=M.roleCap(r),calls=u.calls,callCap=M.config.callCap[r]} end
    local pol=RUM.Config.ns.policy
    local mt={rum=RUM.Metrics.rum,ai=RUM.Metrics.ai,aiShare=RUM.Metrics.aiShare(),aiTarget=pol.aiShare,rumTarget=pol.rumShare,
        kAnalysis=count(M.knowledge.analysis),kDevelop=count(M.knowledge.develop),kReview=count(M.knowledge.review),kMemory=count(M.knowledge.memory.facts),kLessons=count(M.knowledge.lessons),
        saves=RUM.State.saves,lastSaveAt=RUM.State.lastSaveUtc}
    return {steps=steps,usage=ua,mode=M.config.mode,aiPending=M.state.aiPending,pendingJob=M.pendingJob,metrics=mt,
        catalog=M.catalog,requests=M.requests,candidates=M.state.candidates,authorized=M.authorized(),exports=M.state.exports,
        hub={plan=(M.catalog and M.planSummary() or nil),lessons=M.lessonsTop(3),memory=M.memoryNames()}}
end

-- khoi tao: khong bao gio nem loi
pcall(M.loadKeys)
pcall(M.loadConfig)
pcall(M.loadKnowledge)
pcall(M.load)

-- dong bo quy trinh qua Bus: dem dung so lan quet, ghi nhan Record / Analysis
RUM.Bus.on("scan:done",function()
    M.state.scansSeen=(M.state.scansSeen or 0)+1
    RUM.Metrics.note("rum")
    M.save()
end)
RUM.Bus.on("playtest:stop",function(payload)
    payload=type(payload)=="table" and payload or {}
    M.notePlaytestStop(payload.totalEvents,payload.addedEvents)
    RUM.Metrics.note("rum")
    M.save()
end)
RUM.Bus.on("analysis:done",function() M.state.analysisAt=utc();RUM.Metrics.note("rum");M.save() end)

-- kiem thu hoi quy (chay tai runtime khi bam TU KIEM TRA)
RUM.Tests.add("v10.lint: chan loadstring/HttpService/FireServer ngoai whitelist",function()
    local f=M.lint("local x=loadstring('return 1')\nlocal h=game:GetService('HttpService')\n",{})
    if not M.hasErrors(f) then return false,"khong chan loadstring/HttpService" end
    local f2=M.lint("game.ReplicatedStorage.R:FireServer(1)\n",{})
    return M.hasErrors(f2) or false,"FireServer ngoai whitelist khong bi chan"
end)
RUM.Tests.add("v10.lint: ma sach khong bi bao loi",function()
    local f=M.lint("local Players=game:GetService('Players')\nlocal n=#Players:GetPlayers()\nreturn n\n",{})
    return (not M.hasErrors(f)) or false,"bao loi cho ma sach"
end)
RUM.Tests.add("v10.compileCheck: hop le / sai cu phap",function()
    local a=M.compileCheck("return 1")
    if a==nil then return "skip","executor khong co loadstring" end
    local b=M.compileCheck("local = =")
    return (a==true and b==false) or false,"compileCheck"
end)
RUM.Tests.add("v10.token: gon JSON giam byte, giu nghia; gioi han token theo vai tro",function()
    local raw={a={},b="",c=1.23456,d={x=1,y={}},e={1,2,{}},f=false}
    local sl=M.slim(raw)
    if not sl or sl.a~=nil or sl.b~=nil or sl.c~=1.235 or not sl.d or sl.d.x~=1 or sl.d.y~=nil or #sl.e~=2 or sl.f~=false then return false,"slim sai" end
    if #jenc(sl)>=#jenc(raw) then return false,"khong giam byte" end
    local oldMax=M.config.maxOutputTokens
    M.config.maxOutputTokens=2000
    local okCap=M.roleTokens("developer")<=2000 and M.roleTokens("reviewer")<=1536 and M.roleTokens("analyst")<=2000
    M.config.maxOutputTokens=oldMax
    return (okCap and M.roleTokens("developer")<=oldMax) or false,"gioi han token"
end)
RUM.Tests.add("v10.gia tang: chi gui nguyen van co che da doi; co che khong doi chi gui ten",function()
    local function items(statusB)
        return {{system="A",group="g",fields={Action={value={{path="G.R.A"}},status="Observed"}}},
                {system="B",group="g",fields={Action={value={{path="G.R.B"}},status=statusB}}}}
    end
    local function packet(st)
        local un=RUM.Unify.build({items=items(st),a={},deep={},remotes={},ST={keys={}}})
        return M.buildAnalystPacket({last={unified=un},buildAIReport=function() return {economy={n=1}} end},{},{})
    end
    local saved=M.knowledge
    M.knowledge={analysis={},latest=nil,sectionHashes={},mechHashes={},develop={},review={}}
    local ok,err=pcall(function()
        local p1=packet("Observed")
        if not p1 or not p1.mechHashes or not p1.mechHashes.A then error("thieu mechHashes") end
        if #p1.changed.unified.mechanisms~=2 then error("lan dau phai gui du") end
        M.knowledge.latest={mechanisms={}};M.knowledge.mechHashes=p1.mechHashes
        for k,h in pairs(p1.hashes) do M.knowledge.sectionHashes[k]=h end
        local p2=packet("Missing")
        local u=p2.changed.unified
        if not u then error("unified phai thay doi") end
        if #u.mechanisms~=1 or u.mechanisms[1].system~="B" then error("delta sai: "..tostring(#u.mechanisms)) end
        if not u.unchangedMechanisms or u.unchangedMechanisms[1]~="A" then error("thieu ten co che khong doi") end
    end)
    M.knowledge=saved
    return ok,tostring(err)
end)
local function hubEnv(fn)
    local saved={k=M.knowledge,c=M.state.candidates,a=M.state.attempts,p=M.state.plan,u=RUM.Unify.last,cat=M.catalog,ask=M.ask,auth=M.authorized,av=M.avoid,save=M.save}
    M.knowledge={analysis={},latest=nil,sectionHashes={},mechHashes={},develop={},review={},memory={facts={},order={}},lessons={}}
    M.state.candidates={};M.state.attempts={};M.state.plan=nil;M.avoid=nil
    M.save=function() end
    local ok,a,b=pcall(fn)
    M.knowledge=saved.k;M.state.candidates=saved.c;M.state.attempts=saved.a;M.state.plan=saved.p;RUM.Unify.last=saved.u;M.catalog=saved.cat
    M.ask=saved.ask;M.authorized=saved.auth;M.avoid=saved.av;M.save=saved.save
    if not ok then return false,tostring(a) end
    return a,b
end
local function fakeUnified()
    return {mechanisms={
        {system="Shop",verdict="SUPPORTED",remotes={"G.R.Buy"},stateKeys={"Coins"},correlations={{key="Coins"}},gaps={},conflicts={},contradictions={},logic={formulas={},cooldowns={}},evidence={},history={},anomalies={},rules={},verification={ok=2,refs=2},completeness=1,stages={}},
        {system="Mine",verdict="PARTIAL",remotes={"G.R.Dig"},stateKeys={"Ore"},correlations={{key="Ore"}},gaps={{code="x"}},conflicts={},contradictions={},logic={formulas={},cooldowns={}},evidence={},history={},anomalies={},rules={},verification={ok=2,refs=2},completeness=0.5,stages={}},
        {system="Quest",verdict="PARTIAL",remotes={},stateKeys={},correlations={},gaps={},conflicts={},contradictions={},logic={formulas={},cooldowns={}},evidence={},history={},anomalies={},rules={},verification={ok=0,refs=0},completeness=0,stages={}}},
        intel={evolution={placeVersion="5",evolved={},changedWithinVersion={}},cross={edges={{from="Mine",to="Shop",via="Ore",kind="dieu_kien_an",strength="strong"}},cycles={}},anomalies={}}}
end
RUM.Tests.add("v10.hub: Evidence Guard ha FACT, bo tham chieu khong co that, danh dau he thong bia",function()
    return hubEnv(function()
        local d={mechanisms={{system="Shop",summary="x",confidence="FACT",evidenceRefs={"Buy","Ghost"}},{system="Quest",summary="y",confidence="FACT",evidenceRefs={"Quest"}},{system="Invented",summary="z",confidence="FACT",evidenceRefs={}}},
            qaFunctionCandidates={{id="c1",system="Shop",description="d",needs={"Coins","Nope"}}}}
        local u0=M.guardAnalysis({mechanisms={}})
        if u0.guard.status~="unchecked" and next(M.knownSets().systems)==nil then return false,"phai unchecked khi khong co bao cao" end
        RUM.Unify.last=fakeUnified()
        local g=M.guardAnalysis(d)
        local by={}
        for _,m in ipairs(g.mechanisms) do by[m.system]=m end
        if by.Shop.confidence~="FACT" or #by.Shop.evidenceRefs~=1 then return false,"Shop" end
        if by.Quest.confidence~="HYPOTHESIS" or by.Invented.confidence~="HYPOTHESIS" or by.Invented.guard.known then return false,"ha FACT" end
        if g.guard.removedRefs~=1 or #g.guard.unknownSystems~=1 or #g.qaFunctionCandidates[1].needs~=1 or g.guard.unverifiedNeeds~=1 then return false,"dem guard" end
        return true
    end)
end)
RUM.Tests.add("v10.hub: Persistent Memory chi luu dieu SUPPORTED, idempotent, loi thoi khi doi phien ban/co che",function()
    return hubEnv(function()
        RUM.Unify.last=fakeUnified()
        local d=M.guardAnalysis({mechanisms={{system="Shop",summary="mua",confidence="FACT",evidenceRefs={"Buy"}},{system="Mine",summary="dao",confidence="FACT",evidenceRefs={"Dig"}}},qaFunctionCandidates={}})
        M.remember(d,"h1");M.remember(d,"h1")
        local names=M.memoryNames()
        if #names~=1 or names[1]~="Shop" or M.knowledge.memory.facts.shop.confirmations~=1 then return false,"chi Shop, idempotent" end
        M.remember(d,"h2")
        if M.knowledge.memory.facts.shop.confirmations~=2 then return false,"cong don" end
        RUM.Unify.last.intel.evolution.placeVersion="6"
        M.reconcileMemory()
        if #M.memoryNames()~=0 then return false,"phien ban khac phai stale" end
        RUM.Unify.last.intel.evolution={placeVersion="6",evolved={{system="Shop"}},changedWithinVersion={}}
        M.reconcileMemory()
        return M.knowledge.memory.facts.shop==nil,"co che doi phai bi xoa"
    end)
end)
RUM.Tests.add("v10.hub: Adaptive Reasoning + Smart Context chi gui co che lien quan",function()
    return hubEnv(function()
        local a=M.reasoning("developer",{})
        local b=M.reasoning("developer",{mechanisms=6,conflicts=3,contradictions=3,entries=3,retries=2,lines=300,gaps=8})
        if a.level~="brief" or b.level~="deep" or b.tokens>M.config.maxOutputTokens or a.tokens>=b.tokens then return false,"muc/token" end
        RUM.Unify.last=fakeUnified()
        local ctx=M.contextFor("developer",{systems={"Shop"},remotes={}})
        if #ctx.mechanisms~=1 or ctx.mechanisms[1].system~="Shop" then return false,"phai chi co Shop" end
        if #ctx.edges~=1 then return false,"canh lien quan" end
        local full=#M.slimEnc(RUM.Unify.compact(RUM.Unify.last)) 
        return #M.slimEnc(ctx)<full+400,"kich thuoc"
    end)
end)
RUM.Tests.add("v10.hub: Task Decomposition theo he thong + phu thuoc; tien do dung chung",function()
    return hubEnv(function()
        RUM.Unify.last=fakeUnified()
        M.catalog={entries={{id="e1",status="VERIFIED",kind="remote",system="Shop",remotes={"G.R.Buy"},confidence={score=5}},{id="e2",status="VERIFIED",kind="remote",system="Mine",remotes={"G.R.Dig"},confidence={score=4}}}}
        local t1=M.nextTask()
        if not t1 or t1.system~="Mine" then return false,"Mine phai di truoc (Shop phu thuoc Mine)" end
        M.state.candidates["a.lua"]={taskId=t1.id,status="STATIC_FAIL"}
        local t2=M.nextTask()
        if t2 then return false,"Shop phai cho khi Mine dang sua" end
        M.state.candidates["a.lua"].status="STATIC_PASS"
        local t3=M.nextTask()
        if not t3 or t3.system~="Shop" then return false,"Shop sau khi Mine xong" end
        local sum=M.planSummary()
        return (sum.total==2 and sum.developed==1 and sum.pending==1),"tien do"
    end)
end)
RUM.Tests.add("v10.hub: QA Sandbox chay thu that trong moi truong gia lap, co lap, co gioi han",function()
    local wl={"ReplicatedStorage.Remotes.Buy"}
    local shapes={["G.Buy"]={name="Buy",argcMin=2,argcMax=2}}
    local pre="local R=game:GetService('ReplicatedStorage'):WaitForChild('Remotes'):WaitForChild('%s')\n"
    local function run(body,name) return M.sandbox(pre:format(name or "Buy")..body,wl,shapes) end
    local ok=run("return {Name='T',Run=function(ctx) R:FireServer('Sword',1) task.wait() return {pass=true,details={}} end}")
    if ok.status~="PASS" then return false,"good: "..tostring(ok.status).." "..tostring(ok.notes[1]) end
    if run("return {Name='T',Run=function(ctx) R:FireServer('x',1) return {pass=true,details={}} end}","Sell").status~="FAIL" then return false,"remote ngoai whitelist" end
    if run("return {Name='T',Run=function(ctx) R:FireServer('x') return {pass=true,details={}} end}").status~="FAIL" then return false,"sai so tham so" end
    if run("return {Name='T',Run=function(ctx) while true do task.wait() end end}").status~="FAIL" then return false,"vong lap co yield" end
    if M.sandbox("return {Name='T',Run=function(ctx) while true do end end}",wl,shapes).status~="FAIL" then return false,"vong lap khong yield (hook)" end
    if run("return {Name='T',Run=function(ctx) return {pass='yes'} end}").status~="FAIL" then return false,"dang tra ve" end
    local inc=run("return {Name='T',Run=function(ctx) local x=string.format('%d',game) return {pass=true,details={}} end}")
    if inc.status~="INCONCLUSIVE" then return false,"loi do stub phai INCONCLUSIVE: "..tostring(inc.status) end
    M.sandbox("RUM_ESCAPED_GLOBAL=true\n_G.RUM_ESCAPED_G=true\nreturn {Name='T',Run=function() return {pass=true,details={}} end}",wl,shapes)
    if rawget(_G,"RUM_ESCAPED_GLOBAL")~=nil or rawget(_G,"RUM_ESCAPED_G")~=nil then return false,"THOAT sandbox" end
    local vac=run("return {Name='T',Run=function(ctx) return {pass=true,details={}} end}")
    return (vac.status=="PASS" and vac.vacuous==true),"pass rong"
end)
RUM.Tests.add("v10.hub: Error Learning + Cross-Review + Reviewer bi bo dong khong ton tai",function()
    return hubEnv(function()
        local c={hash="h1",findings={{severity="error",rule="busy_loop",message="x"},{severity="warning",rule="sensitive_api",message="y"}}}
        if M.learn(c)~=1 or M.learn(c)~=0 then return false,"learn idempotent" end
        local c2={hash="h2",findings={{severity="error",rule="busy_loop",message="x"},{severity="error",rule="compile",message="z"}}}
        M.learn(c2)
        local top=M.lessonsTop(2)
        if top[1].rule~="busy_loop" or top[1].seen~=2 or not top[1].advice then return false,"top" end
        local cr=M.crossReview({findings={{severity="error",rule="lint"}},review={verdict="PASS"},entryIds={}})
        if cr[1].code~="reviewer_pass_but_static_error" then return false,"cross review" end
        M.catalog={entries={}}
        M.state.candidates["x.lua"]={source="return {}\n",hash="hh1",entryIds={},findings={},status="STATIC_PASS"}
        M.ask=function() return true,'{"verdict":"PASS","issues":[{"severity":"high","line":99,"message":"bia"}]}',{} end
        local ok,_,res=M.runReviewer("x.lua")
        if not ok then return false,"reviewer" end
        local rv=M.state.candidates["x.lua"].review
        if rv.droppedIssues~=1 or rv.verdict~="PASS" then return false,"phai bo issue dong 99" end
        M.state.candidates["y.lua"]={source="return {}\n",hash="hh2",entryIds={},findings={{severity="error",rule="lint",message="e"}},status="STATIC_PASS"}
        M.runReviewer("y.lua")
        local r2=M.state.candidates["y.lua"].review
        return (r2.verdict=="FAIL" and r2.overruled==true and M.state.candidates["y.lua"].status=="STATIC_FAIL"),"ghi de PASS"
    end)
end)
RUM.Tests.add("v10.hub: Smart Retry khong lap phuong an that bai; tranh provider khi that bai lap lai",function()
    return hubEnv(function()
        M.authorized=function() return true,"t" end
        M.catalog={entries={}}
        local reply
        M.ask=function() return true,reply,{} end
        local function file(src) return "=== FILE: x.lua ===\n"..src.."\n=== END FILE ===" end
        M.state.candidates["x.lua"]={source="A",hash=M.hash("A"),entryIds={},round=0,findings={{severity="error",rule="busy_loop",message="vong lap"}},status="STATIC_FAIL"}
        reply=file("A")
        local ok,res=M.runFix("x.lua")
        if ok or res~="repeated_failed_solution" then return false,"phai tu choi cung phuong an: "..tostring(res) end
        reply=file("B")
        local ok2,res2=M.runFix("x.lua")
        if not ok2 or M.state.candidates["x.lua"].hash~=M.hash("B") or not M.state.candidates["x.lua"].prevRules.busy_loop then return false,"sua B" end
        -- B cung that bai cung loi: sig cu giu
        local c=M.state.candidates["x.lua"]
        c.findings={{severity="error",rule="busy_loop",message="vong lap"}};c.status="STATIC_FAIL";c.round=0
        reply=file("A")
        local ok3,res3=M.runFix("x.lua")
        if ok3 or res3~="repeated_failed_solution" then return false,"A da that bai, khong duoc quay lai: "..tostring(res3) end
        local a=M.state.attempts[M.attemptSig("x.lua",c.findings)]
        return (a and a.fails>=3 and M.avoid and M.avoid.developer==M.lastProvider.developer),"ghi nhan that bai"
    end)
end)
RUM.Tests.add("v10.hub: Quality Gate chan xuat khi thieu bat ky dieu kien nao",function()
    return hubEnv(function()
        RUM.Unify.last=fakeUnified()
        M.catalog={entries={}}
        local function cand() return {source="return {}",hash="g1",entryIds={},findings={},compile="ok",status="STATIC_PASS",sandbox={status="PASS",violations={}},review={verdict="PASS",issues={}},runtime={pass=true}} end
        M.state.candidates["g.lua"]=cand()
        if not M.qualityGate("g.lua").pass then return false,"day du phai PASS" end
        local function breaks(mut,id)
            local c=cand();mut(c);M.state.candidates["g.lua"]=c
            local g=M.qualityGate("g.lua")
            if g.pass then return false end
            for _,x in ipairs(g.checks) do if x.id==id and not x.ok then return true end end
            return false
        end
        if not breaks(function(c) c.findings={{severity="error",rule="lint",message="e"}} end,"lint") then return false,"lint" end
        if not breaks(function(c) c.compile="unavailable" end,"compile") then return false,"compile" end
        if not breaks(function(c) c.findings={{severity="warning",rule="evidence_guard",message="k"}} end,"evidence_guard") then return false,"evidence" end
        if not breaks(function(c) c.sandbox={status="FAIL",violations={}} end,"sandbox") then return false,"sandbox" end
        if not breaks(function(c) c.review=nil end,"reviewer") then return false,"reviewer" end
        if not breaks(function(c) c.runtime=nil end,"runtime_confirmed") then return false,"runtime" end
        M.state.candidates["g.lua"]=cand()
        M.state.candidates["g.lua"].runtime=nil
        local ok,why=M.confirmRuntime("g.lua",true,"ok")
        if not ok then return false,"confirmRuntime khi gate du: "..tostring(why) end
        M.state.candidates["g.lua"].status="STATIC_PASS";M.state.candidates["g.lua"].review=nil
        local ok2,why2=M.confirmRuntime("g.lua",true,"ok")
        return (not ok2 and tostring(why2):find("quality_gate_failed:reviewer",1,true)~=nil),"chan confirmRuntime khi chua review"
    end)
end)
RUM.Tests.add("v10.hub: chat luong du lieu LOW chan xuat, HIGH/chua cham khong chan; goi Analyst mang co giao tiep",function()
    return hubEnv(function()
        RUM.Unify.last=fakeUnified()
        M.catalog={entries={}}
        M.state.candidates["q.lua"]={source="return {}",hash="q1",entryIds={},findings={},compile="ok",status="STATIC_PASS",sandbox={status="PASS",violations={}},review={verdict="PASS",issues={}},runtime={pass=true}}
        M.dq=nil
        if not M.qualityGate("q.lua").pass then return false,"chua cham phai khong chan" end
        M.noteDataQuality({dataQuality={level="LOW",score=0.3},commFlags={{remote="Buy",flags={"confounded"}}}})
        local g=M.qualityGate("q.lua")
        local blocked=false
        for _,x in ipairs(g.checks) do if x.id=="data_quality" and not x.ok then blocked=true end end
        if g.pass or not blocked then return false,"LOW phai chan" end
        M.noteDataQuality({dataQuality={level="HIGH",score=0.95}})
        local ok=M.qualityGate("q.lua").pass
        M.dq=nil
        return ok,"HIGH khong chan"
    end)
end)
RUM.Tests.add("v10.redact: che API key",function()
    local t=M.redact("k=AIzaSyA1234567890abcdef va gsk_abcdefghijk123")
    return (not t:find("AIza",1,true) and not t:find("gsk_",1,true)) or false,t
end)
RUM.Tests.add("v10.ngan sach: tong 3 vai tro khop ngan sach phien",function()
    local a,d,r=M.roleCap("analyst"),M.roleCap("developer"),M.roleCap("reviewer")
    local B=M.config.sessionByteBudget
    return (a+d+r<=B and a+d+r>=B-3) or false,("tong %d / %d"):format(a+d+r,B)
end)
RUM.Tests.add("v10.quy trinh: khong bo qua Scan1 -> Record -> Scan2",function()
    if not RUM.Config.ns.policy.strictFlow then return "skip","strictFlow dang tat" end
    local savedState,savedJob=M.state,M.pendingJob
    M.state={version=0,candidates={},verified={},fixRounds=0,scansSeen=0,exports={},history={},flow={}}
    M.pendingJob=nil
    local ok,ev=pcall(M.evaluate,{scans=2,db={playtest={totalEvents=0}}})
    M.state,M.pendingJob=savedState,savedJob
    if not ok then return false,tostring(ev) end
    return (ev.scan1.status=="done" and ev.playtest.status=="todo" and ev.scan2.status=="todo" and ev.analysis.status=="blocked") or false,"sai thu tu"
end)
RUM.Tests.add("v10.quy trinh: SCAN -> REC stop -> SCAN khong can mo tab AI",function()
    if not RUM.Config.ns.policy.strictFlow then return "skip","strictFlow dang tat" end
    local savedState,savedJob=M.state,M.pendingJob
    local ok,result,note=pcall(function()
        M.state={version=0,candidates={},verified={},fixRounds=0,scansSeen=0,exports={},history={},flow={}}
        M.pendingJob=nil
        local n=M.config.minPlaytestEvents
        local ctx={scans=0,db={playtest={totalEvents=n}}}
        if M.notePlaytestStop(n,n) then return false,"REC truoc SCAN" end
        M.state.scansSeen=1;ctx.scans=1
        if M.notePlaytestStop(n,0) then return false,"REC rong/merge that bai" end
        if M.notePlaytestStop(n-1,n-1) then return false,"REC chua du nguong" end
        -- No evaluate call before recording stops or before the next scan.
        if not M.notePlaytestStop(n,n) or M.state.flow.scansAtRec~=1 then return false,"mat moc REC" end
        M.state.scansSeen=2;ctx.scans=2
        if M.notePlaytestStop(n,n) or M.state.flow.scansAtRec~=1 then return false,"lap moc REC" end
        local ev=M.evaluate(ctx)
        if ev.scan1.status~="done" or ev.playtest.status~="done" or ev.scan2.status~="done" or ev.analysis.status~="ready" then return false,"doi SCAN thua" end
        -- Old cumulative events alone cannot establish the recording order.
        M.state.flow={};M.state.scansSeen=2
        local stale=M.evaluate(ctx)
        return stale.playtest.status=="todo" and stale.scan2.status=="todo" and stale.analysis.status=="blocked","du lieu cu khong phai REC moi"
    end)
    M.state,M.pendingJob=savedState,savedJob
    if not ok then return false,tostring(result) end
    return result,note
end)
return M
end)
if okV10 and type(resV10)=="table" then V10=resV10 else warn("[RUM V10] core load error: "..tostring(resV10)) end
end


local function scanOnce()
    if closed or busy or RUM.V11.exporting or RUM.V11.testsRunning or (V7.rec and V7.rec.finalizing) then return end
    busy=true
    pcall(RUM.V11.segStart,"scan")
    scanBtn.Text="ĐANG QUÉT..."
    paused=false
    pauseBtn.Text="TẠM DỪNG"
    setProgress(0,1)
    log("INFO","Bắt đầu quét client.")
    updateStatus("Đang quét Instance client nhìn thấy...")
    task.spawn(function()
        local started=os.clock()
        local stage="enumeration"
        local scanId=V7.sessionId.."-"..("%03d"):format(sequence+1)
        local outerOk,outerError=xpcall(function()
        RUM.Scanner.setStage("enumeration")
        log("INFO","Stage: enumeration")
        V9.profStage(scanId,"enumeration")
        local ok, descendants, rootErrors, rootStatus, sourceRoot=pcall(collectGameInstances)
        if not ok then
            busy=false
            scanBtn.Text="SCAN"
            log("ERROR","GetDescendants: "..tostring(descendants))
            updateStatus("Không thể lấy danh sách Instance. Xem Debug.",true)
            return
        end
        log("INFO",("Stage: enumeration complete; count=%d; elapsed=%.2fs"):format(#descendants,os.clock()-started))
        stage="inventory";RUM.Scanner.setStage(stage)
        V9.profStage(scanId,"inventory")
        if #descendants>HISTORY_RECORD_BUDGET/2 and #histories>0 then
            local retained=#descendants
            for _,old in ipairs(histories) do retained=retained+old.total end
            while #histories>0 and retained>HISTORY_RECORD_BUDGET do
                local old=table.remove(histories)
                retained=retained-old.total
                log("WARN","Giai phong lich su #"..old.sequence.." truoc khi quet lon; file da xuat khong bi xoa.")
            end
            selectedIndex=1
            renderHistory()
        end
        local ids=setmetatable({}, {__mode="k"})
        local nextId=0
        local function idFor(inst)
            if not inst or inst==game then return "ROOT" end
            local v=ids[inst]
            if not v then
                nextId=nextId+1
                v="I"..tostring(nextId)
                ids[inst]=v
            end
            return v
        end
        local scanTime=os.time()
        local streamingAtScan=tryProperty(workspace,"StreamingEnabled")
        local streamingStatus=type(streamingAtScan)=="boolean" and "observed" or "unavailable"
        local records, byClass, byRoot={}, {}, {}
        local cats={Remote=0,Script=0,Module=0,GUI=0,Value=0,Interaction=0,Other=0}
        local diag={propertyAttempts=0,propertyNil=0,propertyEncoded=0,propertyErrors=0,conversionErrors=0,attributeErrors=0,tagErrors=0,recordErrors=0,samples={}}
        local failed,excludedUI,invalidClass,detached=0,0,0,0
        local gameCount=0
        local scriptRefs,remoteRefs={}, {}
        local rootCounts={}
        local function rootCounter(label)
            if not rootCounts[label] then rootCounts[label]={visited=0,retained=0,excludedScannerUI=0,readFailed=0} end
            return rootCounts[label]
        end
        -- quet tang dan (mac dinh TAT): doi tuong da giong het >= stableScans lan quet lien tiep, khong co attribute, khong thuoc lop dong
        -- (ValueBase/Humanoid) thi dung lai thuoc tinh thay vi doc lai. Quet day du khi: tat tang dan, lan dau, moi fullEvery lan,
        -- doi phien ban place, hoac nguoi dung bat buoc. Moi lan quet doc lai ~1/revalidateDiv doi tuong de kiem lai.
        local incCfg=RUM.Config.ns.scanner
        local incOn=incCfg.incremental==true
        local inc=RUM.Scanner.inc
        if incOn then
            if not inc then inc={cache=setmetatable({},{__mode="k"}),scanNo=0};RUM.Scanner.inc=inc end
            inc.scanNo=inc.scanNo+1
        end
        local incFull=true
        local incStats={mode="full",reused=0,read=0}
        if incOn then
            local okPv,pvNow=pcall(function() return game.PlaceVersion end)
            incFull=RUM.Scanner.incFullScan(inc,incCfg,okPv and pvNow or nil)
            incStats.mode=incFull and "full(incremental-on)" or "incremental"
        end
        for i,inst in ipairs(descendants) do
            if closed then return end
            local origin=sourceRoot[inst] or "Unknown"
            local rc=rootCounter(origin)
            rc.visited=rc.visited+1
            local good,record=pcall(function()
                if inst==screen or inst:IsDescendantOf(screen) then return nil end
                local parent=inst.Parent
                local path=safePath(inst)
                local name=inst.Name
                local class=inst.ClassName
                if class=="" then invalidClass=invalidClass+1; readIssue(diag,"propertyErrors",inst,"ClassName","empty class") end
                if not parent then detached=detached+1 end
                local cat=category(inst)
                local props,attributes,attrCount,tags
                local ent=incOn and inc.cache[inst] or nil
                if ent and RUM.Scanner.canReuse(ent,incFull,incCfg,i,inc.scanNo,inst:IsA("ValueBase") or class=="Humanoid",path,class,name) then
                    props=RUM.Util.deepCopy(ent.props)
                    attributes=RUM.Util.deepCopy(ent.attributes)
                    attrCount=ent.attrCount
                    tags=RUM.Util.deepCopy(ent.tags)
                    incStats.reused=incStats.reused+1
                else
                    props,attributes,attrCount,tags=detailsFor(inst,diag)
                    incStats.read=incStats.read+1
                    if incOn then
                        if ent and ent.path==path and ent.class==class and ent.name==name and RUM.Util.stable(ent.props)==RUM.Util.stable(props)
                            and RUM.Util.stable(ent.attributes)==RUM.Util.stable(attributes) and RUM.Util.stable(ent.tags)==RUM.Util.stable(tags) then
                            ent.stable=ent.stable+1
                        else
                            inc.cache[inst]={path=path,class=class,name=name,props=props,attributes=attributes,attrCount=attrCount,tags=tags,stable=0}
                        end
                    end
                end
                local rootName=origin
                local platform=(rootName=="CorePackages" or rootName=="CoreGui" or
                    rootName=="CoreScriptService" or rootName=="RobloxReplicatedStorage" or
                    rootName=="PluginGuiService")
                local row={
                    instanceId=idFor(inst),parentId=idFor(parent),name=name,
                    className=class~="" and class or "Unknown",path=path,category=cat,root=rootName,
                    scope=platform and "RobloxCore" or "ClientGame",
                }
                local depth=0
                do
                    local p=parent
                    while p and p~=game and depth<200 do depth=depth+1;p=p.Parent end
                end
                row.depth=depth
                local okKids,kidCount=pcall(function() return #inst:GetChildren() end)
                if okKids then row.childCount=kidCount end
                if POSITION_CLASSES[class] and inst:IsDescendantOf(workspace) then
                    local skipPosition=false
                    if class=="Humanoid" then
                        local okOwner,owner=pcall(function() return parent and Players:GetPlayerFromCharacter(parent) end)
                        if okOwner and owner then skipPosition=true else row.npc=true end
                    end
                    if not skipPosition then
                        local wp=worldPositionOf(inst)
                        if wp then row.worldPosition=wp end
                    end
                end
                if next(props) then row.properties=props end
                if attributes then row.attributes=attributes end
                if attrCount>0 then row.attributeCount=attrCount end
                if tags then row.tags=tags end
                return row
            end)
            if good and record then
                rc.retained=rc.retained+1
                records[#records+1]=record
                pcall(V7.collect,inst,record,scriptRefs,remoteRefs)
                byClass[record.className]=(byClass[record.className] or 0)+1
                byRoot[record.root]=(byRoot[record.root] or 0)+1
                cats[record.category]=cats[record.category]+1
                if record.scope=="ClientGame" then gameCount=gameCount+1 end
            elseif not good then
                rc.readFailed=rc.readFailed+1
                failed=failed+1
                readIssue(diag,"recordErrors",inst,"record",record)
            else
                rc.excludedScannerUI=rc.excludedScannerUI+1
                excludedUI=excludedUI+1
            end
            if i%350==0 then
                setProgress(i,#descendants)
                updateStatus(("Đang quét %d/%d..."):format(i,#descendants))
                task.wait()
                while paused and not closed do task.wait(0.2) end
            end
        end
        if closed then return end
        -- Release the enumeration array before collecting diagnostics.
        local enumeratedCount=#descendants
        descendants=nil
        sourceRoot=nil
        for label,counts in pairs(rootCounts) do
            rootStatus[label]=rootStatus[label] or {}
            rootStatus[label].accounting=counts
        end
        log("INFO",("Stage: inventory complete; records=%d; elapsed=%.2fs"):format(#records,os.clock()-started))
        stage="observation";RUM.Scanner.setStage(stage)
        V9.profStage(scanId,"observation")
        local samples,transitions={},{}
        local previous={}
        local transitionTotal,observationErrors=0,0
        local mode=qaMode()
        log("INFO","QA observation mode: "..mode)
        log("INFO","Quan sat cuc bo: 5 mau, luu baseline va thay doi, khong gioi han 2.500.")
        scanBtn.Text="QUAN SÁT..."
        V7.skipKnown=V7.INCREMENTAL_SOURCE and MDB.sourceSkipSet(masterDb) or nil
        local srcJob=V7.startSource(scriptRefs)
        local remoteBase=V7.inventoryBase(remoteRefs)
        remoteRefs=nil
        local recorder,eventTimeline
        do
            local okR,res=pcall(startEventRecorder,idFor,mode)
            if okR then
                recorder=res
                log("INFO",("Ghi su kien: cua so %d giay, toi da %d su kien."):format(EVENT_WINDOW_SECONDS,EVENT_MAX))
            else
                eventTimeline={status="failed",error=tostring(res):sub(1,300)}
                log("WARN","Event recorder: "..tostring(res))
            end
        end
        for n=1,SAMPLE_COUNT do
            if closed then return end
            updateStatus(("Đang quan sát trạng thái %d/%d"):format(n,SAMPLE_COUNT))
            local observedAt=os.time()
            local rr,ee,ss,coverage,count,observationDiag,tagCount=observeLocal(idFor,mode)
            observationErrors=observationErrors+ee
            local sample={sample=n,timestamp=observedAt,observed=count,byGroup=coverage,readErrors=ee,omittedByLimit=ss,propertyDiagnostics=observationDiag,taggedCandidates=tagCount}
            if n==1 then
                local baseline={}
                for _,r in pairs(rr) do baseline[#baseline+1]=r end
                sample.baseline=baseline
            else
                local changed,added,missing=compareState(previous,rr)
                sample.changes=changed;sample.added=added;sample.notObserved=missing
                transitions[#transitions+1]={fromSample=n-1,toSample=n,changed=#changed,appeared=#added,notObserved=#missing}
                transitionTotal=transitionTotal+#changed
            end
            samples[#samples+1]=sample
            previous=rr
            log(ee>0 and "WARN" or "INFO",("Mau %d: %d trang thai, %d loi doc; %d bo qua do gioi han"):format(n,count,ee,ss))
            setProgress(n,SAMPLE_COUNT)
            if n<SAMPLE_COUNT then task.wait(SAMPLE_INTERVAL) end
        end
        if recorder then
            local window=EVENT_WINDOW_SECONDS
            scanBtn.Text="GHI SỰ KIỆN..."
            while not closed do
                local elapsed=os.clock()-recorder.startedAt
                if elapsed>=window then break end
                updateStatus(("Dang ghi su kien client: con %d giay. Hay thao tac binh thuong trong game."):format(math.ceil(window-elapsed)))
                setProgress(elapsed,window)
                task.wait(math.min(1,window-elapsed))
            end
            if closed then return end
            eventTimeline=recorder.finish()
            log("INFO",("Su kien: %d ghi nhan; bo %d (gioi han tong), %d (gioi han doi tuong), %d (gioi han lop)."):format(
                eventTimeline.count,eventTimeline.dropped.byTotalLimit,eventTimeline.dropped.perInstanceLimit,eventTimeline.dropped.perClassLimit))
        end
        log("INFO",("Stage: observation complete; elapsed=%.2fs"):format(os.clock()-started))
        while not srcJob.finished and not closed do
            updateStatus(("Dang doc source script client %d/%d..."):format(srcJob.done,srcJob.total))
            task.wait(0.25)
        end
        scriptRefs=nil
        stage="integrity";RUM.Scanner.setStage(stage)
        V9.profStage(scanId,"integrity")
        local initialIds,missingParents={},0
        for _,r in ipairs(records) do initialIds[r.instanceId]=true end
        local duplicateIds,seenIds=0,{}
        local duplicatePaths,seenPaths=0,{}
        local withProperties,withAttributes,withTags=0,0,0
        local fieldCoverageByClass={}
        for _,r in ipairs(records) do
            if r.parentId~="ROOT" and not initialIds[r.parentId] then missingParents=missingParents+1 end
            if seenIds[r.instanceId] then duplicateIds=duplicateIds+1 end
            seenIds[r.instanceId]=true
            if seenPaths[r.path] then duplicatePaths=duplicatePaths+1 end
            seenPaths[r.path]=true
            local cov=fieldCoverageByClass[r.className]
            if not cov then
                cov={records=0,withProperties=0,withAttributes=0,withTags=0}
                fieldCoverageByClass[r.className]=cov
            end
            cov.records=cov.records+1
            if r.properties then withProperties=withProperties+1;cov.withProperties=cov.withProperties+1 end
            if r.attributes then withAttributes=withAttributes+1;cov.withAttributes=cov.withAttributes+1 end
            if r.tags then withTags=withTags+1;cov.withTags=cov.withTags+1 end
        end
        seenPaths=nil
        local balanced=enumeratedCount==#records+excludedUI+failed
        log(balanced and "INFO" or "ERROR",("Doi chieu: %d = %d luu + %d UI loai + %d loi"):format(enumeratedCount,#records,excludedUI,failed))
        if detached>0 then log("WARN",("%d ban ghi khong con Parent luc doc"):format(detached)) end
        if duplicateIds>0 then log("ERROR","Duplicate ID: "..duplicateIds) end
        if missingParents>0 then log("WARN",("%d tham chiếu cha không nằm trong ảnh chụp ban đầu"):format(missingParents)) end
        for _,err in ipairs(rootErrors) do log("WARN",err) end
        if streamingAtScan==true then
            log("WARN","StreamingEnabled: Workspace chi gom doi tuong da tai den client.")
        elseif streamingStatus~="observed" then
            log("WARN","Khong doc duoc StreamingEnabled; khong xac nhan duoc pham vi Workspace.")
        end
        log("INFO","Pham vi loai tru: server script/data, nhanh Players khac. Source client + Remote do V7 ghi thu dong. Chi metadata media.")
        sequence=sequence+1
        local snap={
            sequence=sequence,sessionId=V7.sessionId,scanId=scanId,stamp=scanTime,streamingEnabled=streamingAtScan,streamingStatus=streamingStatus,
            timeString=os.date("%d/%m/%Y  %H:%M:%S",scanTime),
            total=#records,gameCount=gameCount,errors=failed,
            records=records,byClass=byClass,byRoot=byRoot,categories=cats,
            readDiagnostics=diag,durationSeconds=os.clock()-started,rootStatus=rootStatus,
            observation={samples=samples,transitions=transitions,readErrors=observationErrors,changedAcrossSamples=transitionTotal,mode=mode,scope=mode=="basic" and "basic local visibility and scalar state" or "local state plus explicitly tagged developer QA objects; tagged display text and attributes",format="baseline_then_deltas",limitations="samples are not atomic; absence does not prove removal; IDs for new objects may not be present in initial inventory; no action attribution; remote traffic is recorded separately and passively under communication; sampling may miss short events; text inputs not collected in observation; tagged data must be non-sensitive"},
            integrity={unresolvedParentReferences=missingParents,rootErrors=rootErrors,duplicateIds=duplicateIds,duplicatePathExtraRecords=duplicatePaths,enumerated=enumeratedCount,retained=#records,excludedScannerUI=excludedUI,failedRecords=failed,accountingBalanced=balanced,unknownClassRecords=invalidClass,detachedAtRead=detached,withProperties=withProperties,withAttributes=withAttributes,withTags=withTags,fieldCoverageByClass=fieldCoverageByClass},
        }
        stage="analysis";RUM.Scanner.setStage(stage)
        V9.profStage(scanId,"analysis")
        snap.eventTimeline=eventTimeline or {status="not_recorded"}
        snap.sourceLayer=srcJob.result
        snap.sourceTexts=srcJob.texts
        snap.remoteInvBase=remoteBase
        do
            updateStatus("Dang quet Instance ngoai cay (nil) va module da nap...")
            local okX,resX=pcall(V7.collectExtra,function() if closed then error("Scan cancelled") end task.wait() end)
            if closed then return end
            snap.extraCoverage=(okX and type(resX)=="table") and resX or {status="failed",error=tostring(resX):sub(1,200)}
            log(snap.extraCoverage.status=="ok" and "INFO" or "WARN","Coverage mo rong ("..tostring(snap.extraCoverage.status).."): "..tostring(snap.extraCoverage.summary or snap.extraCoverage.error))
        end
        updateStatus("Dang lap chi muc bang chung QA...")
        snap.qaEvidence=buildEvidence(snap.observation,function()
            if closed then error("Scan cancelled") end
            task.wait()
        end)
        log("INFO",("QA evidence: %s; %d systems; %d declarations; readiness not established."):format(snap.qaEvidence.status,snap.qaEvidence.systemCount,snap.qaEvidence.declaredObjects))
        updateStatus("Dang phan tich cau truc (explorer / module / runtime / gameplay)...")
        local okAnalysis,analysis=pcall(buildAnalysis,snap,function()
            if closed then error("Scan cancelled") end
            task.wait()
        end)
        if closed then return end
        if okAnalysis then
            snap.analysis=analysis
            log("INFO",("Phan tich: %d module, %d remote (inventory), %d prompt, %d GUI goc, %d doi tuong bien dong, %d cum chuc nang (co-location)."):format(
                analysis.modules.count,analysis.gameplay.remotes.total,analysis.gameplay.interaction.promptCount,
                analysis.gameplay.gui.screenGuiCount,analysis.runtime.changedObjects,#analysis.gameplay.featureClusters))
        else
            snap.analysis={schema="RUM_ANALYSIS_V1",status="failed",error=tostring(analysis):sub(1,300)}
            log("ERROR","Phan tich that bai: "..tostring(analysis))
        end
        stage="published diagnostics";RUM.Scanner.setStage(stage)
        V9.profStage(scanId,"published diagnostics")
        updateStatus("Dang tong hop bao cao QA tuy chon...")
        local reader
        if RUM.Storage.caps().read then
            reader=function(filename) return (RUM.Storage.read(filename)) end
        end
        snap.unifiedReport=buildUnifiedReport(snap,reader,function(raw)
            return game:GetService("HttpService"):JSONDecode(raw)
        end,game.PlaceId,game.GameId)
        log(snap.unifiedReport.status=="scan_plus_qa_summaries" and "INFO" or
            ((snap.unifiedReport.inputStatus=="not_provided" or snap.unifiedReport.inputStatus=="reader_unavailable") and "INFO" or "WARN"),
            ("Unified QA: %s; %d sources, %d entries; readiness not established."):format(
                snap.unifiedReport.inputStatus,snap.unifiedReport.importedSources,snap.unifiedReport.importedEntries))
        -- Do not read arbitrary UI, executor globals or tool files. Only the explicit
        -- developer-published data channel, and only with the existing QA opt-in.
        snap.publishedDiagnostics=buildPublishedDiagnostics(snap,mode~="basic" and qaMode()~="basic",function(name)
            local folder=game:GetService("ReplicatedStorage"):FindFirstChild("RUM_QA_Diagnostics")
            if not folder or not folder:IsA("Folder") then return nil end
            local value=folder:FindFirstChild(name)
            if not value or not value:IsA("StringValue") then return nil end
            return value.Value
        end,function(raw) return game:GetService("HttpService"):JSONDecode(raw) end,game.PlaceId,game.GameId,os.time())
        log("INFO",("Published QA diagnostics: %s; %d sources, %d entries."):format(
            snap.publishedDiagnostics.status,snap.publishedDiagnostics.importedSources,snap.publishedDiagnostics.importedEntries))
        for _,source in ipairs(snap.publishedDiagnostics.sources or {}) do
            log("INFO","Published channel: "..tostring(source.id).." | "..tostring(source.status))
        end
        stage="comparison and history";RUM.Scanner.setStage(stage)
        V9.profStage(scanId,"comparison and history")
        do
            local prevSnap=histories[1]
            if prevSnap then
                updateStatus("Dang so sanh voi lan quet #"..prevSnap.sequence.."...")
                local okC,cmp=pcall(compareSnapshots,prevSnap,snap,function()
                    if closed then error("Scan cancelled") end
                    task.wait()
                end)
                if closed then return end
                if okC then
                    snap.comparison=cmp
                    log("INFO",("So sanh voi #%d: +%d moi, %d khong thay, %d doi thuoc tinh."):format(
                        prevSnap.sequence,cmp.summary.added,cmp.summary.notObservedNow,cmp.summary.changed))
                else
                    snap.comparison={status="failed",error=tostring(cmp):sub(1,300)}
                    log("ERROR","So sanh that bai: "..tostring(cmp))
                end
            else
                snap.comparison={status="no_previous_scan",note="Quet it nhat hai lan trong mot phien de co so sanh."}
            end
        end
        do
            local snaps={snap}
            if histories[1] then snaps[#snaps+1]=histories[1] end
            if histories[2] then snaps[#snaps+1]=histories[2] end
            updateStatus("Dang gop "..#snaps.." lan quet (on dinh / thoang qua / doi lap lai)...")
            local okS,stab=pcall(computeStability,snaps,function()
                if closed then error("Scan cancelled") end
                task.wait()
            end)
            if closed then return end
            if okS then
                snap.stability=stab
                if stab.status=="computed" then
                    log("INFO",("Gop %d lan quet: %d on dinh, %d thoang qua, %d doi lap lai."):format(
                        #stab.scansUsed,stab.stableObjects,stab.transientCount,stab.changedRepeatedly))
                else
                    log("INFO","Gop lan quet: "..tostring(stab.status))
                end
            else
                snap.stability={status="failed",error=tostring(stab):sub(1,300)}
                log("ERROR","Gop lan quet that bai: "..tostring(stab))
            end
        end
        local uiFlow=snap.analysis and snap.analysis.runtime and snap.analysis.runtime.uiFlow
        local inter=snap.analysis and snap.analysis.runtime and snap.analysis.runtime.interactions
        local spatial=snap.analysis and snap.analysis.spatial
        log("INFO",("Luong UI: %s (%d panel). Tuong tac: %s (%d). Khong gian: %s (%d cum)."):format(
            tostring(uiFlow and uiFlow.status),uiFlow and uiFlow.panelCount or 0,
            tostring(inter and inter.status),inter and inter.interactionCount or 0,
            tostring(spatial and spatial.status),spatial and spatial.clusterCount or 0))
        if snap.total>HISTORY_RECORD_BUDGET then
            log("WARN",("Snapshot #%d: %d > %d ban ghi. Giu snapshot moi; gioi han lich su khong phai gioi han RAM."):format(snap.sequence,snap.total,HISTORY_RECORD_BUDGET))
        end
        V9.profStage(scanId,"layers_refresh")
        pcall(V7.refresh,snap)
        V9.profStage(scanId,"mechanisms")
        do
            RUM.Scanner.setStage("mechanisms")
            updateStatus("Dang phan tich co che (50 danh muc, ho so 20 truong)...")
            local okM,resM=pcall(V8M.build,snap,function() task.wait();while paused and not closed do task.wait(0.2) end end)
            if okM and type(resM)=="table" then
                snap.mechanismAnalysis=resM.mechanisms;snap.featureReadiness=resM.readiness;snap.missingData=resM.missing;snap.genre=resM.genre
                log("INFO",("Co che: %d/%d danh muc co bang chung; the loai goi y: %s (chua hieu chuan)."):format(resM.mechanisms.detected,resM.mechanisms.detectable,tostring(resM.genre.result)))
            else
                snap.mechanismAnalysis={status="failed",error=tostring(resM):sub(1,300)}
                log("ERROR","Mechanism analysis: "..tostring(resM))
            end
        end
        if closed then return end
        do
            V9.profStage(scanId,"master_merge")
            RUM.Scanner.setStage("master")
            updateStatus("Dang hop nhat vao Master Database (chong trung)...")
            local pauseFn=function() if closed then error("Scan cancelled") end;task.wait();while paused and not closed do task.wait(0.2) end end
            local okD,repD=pcall(MDB.merge,masterDb,snap,pauseFn)
            if closed then return end
            if okD and type(repD)=="table" and not repD.skipped then
                snap.masterMerge=repD
                do
                    local okE,repE=pcall(MDB.mergeExtra,masterDb,snap)
                    if not okE then log("ERROR","Master coverage mo rong: "..tostring(repE))
                    elseif type(repE)=="table" and not repE.skipped then log("INFO",("Master coverage mo rong: %d muc moi (%s)."):format(repE.added or 0,tostring(repE.status))) end
                end
                local ob=repD.objects
                log("INFO",("Master #%d: %d doi tuong moi, %d doi, %d khong doi (khong luu lai), %d khong quan sat, %d quay lai."):format(repD.sequence,ob.new,ob.changed,ob.unchanged,ob.notObserved,ob.returned))
                log("INFO",("Master: script %d moi/%d khong doi/%d cap nhat; Remote %d moi/%d cap nhat; raw call %d moi, %d trung bo qua."):format(
                    repD.scripts.new,repD.scripts.unchanged,repD.scripts.updated,repD.remotes.new,repD.remotes.updated,repD.raw.added,repD.raw.duplicates))
                local okA,resA=pcall(MDB.analyze,masterDb,snap,V8M,function() task.wait();while paused and not closed do task.wait(0.2) end end)
                if okA and type(resA)=="table" then
                    log("INFO",("Master co che: %d/%d danh muc co bang chung (gop %d lan quet; rieng lan nay: %d)."):format(
                        resA.mechanisms.detected,resA.mechanisms.detectable,#masterDb.scans,(snap.mechanismAnalysis and snap.mechanismAnalysis.detected) or 0))
                else
                    log("ERROR","Master analysis: "..tostring(resA))
                end
            else
                log(okD and "WARN" or "ERROR","Master merge: "..tostring(okD and (repD and repD.reason) or repD))
            end
            local okI,issues=pcall(MDB.integrity,masterDb,snap)
            masterDb.lastIssues=okI and issues or {{code="integrity_check_failed",severity="error",what="Kiem tra nhat quan loi.",probableCause=tostring(issues),evidence={},nextStep="Bao loi."}}
            for _,iss in ipairs(masterDb.lastIssues) do
                log(iss.severity=="error" and "ERROR" or (iss.severity=="warn" and "WARN" or "INFO"),
                    ("[%s] %s Nguyen nhan co the: %s Buoc tiep: %s"):format(iss.code,iss.what,iss.probableCause,iss.nextStep))
            end
            if okD and type(repD)=="table" and not repD.skipped then
                local okV2,v2e=pcall(V9.dbAfterMerge,masterDb,repD,snap,"scan_merge")
                if okV2 and type(v2e)=="table" then
                    log("INFO",("Master V2: version %d, hash %s, %d trung noi dung da loai, %d van de nhat quan."):format(v2e.version,v2e.hash,v2e.contentDuplicatesRemovedThisMerge,#(masterDb.v2.issues or {})))
                else log("ERROR","Master V2: "..tostring(v2e)) end
            end
            V9.profStage(scanId,"v9_systems")
            RUM.Scanner.setStage("deep analysis")
            updateStatus("Dang phan tich 12 he thong chuyen sau (V9)...")
            local okV9,resV9=pcall(V9.analyzeAll,masterDb,snap,pauseFn)
            if closed then return end
            if okV9 and type(resV9)=="table" then
                local rs=(resV9.ruleValidation and resV9.ruleValidation.summary) or {}
                log("INFO",("V9: %d goi (%d hop le), %d khoa state; rule PASS %d / FAIL %d / NO DATA %d / BLOCKED %d / UNVERIFIABLE %d; spec=%s."):format(
                    resV9.basis.callsConsidered,resV9.basis.validCalls,resV9.basis.stateKeys,rs.PASS or 0,rs.FAIL or 0,rs["NO DATA"] or 0,rs.BLOCKED or 0,rs.UNVERIFIABLE or 0,tostring(resV9.spec.status)))
            else
                log("ERROR","V9 analysis: "..tostring(resV9))
            end
            -- doan ghi nhan giao tiep ke tiep bat dau tu day (khong xoa du lieu choi giua cac lan quet)
            pcall(V7.beginScan,V7.sessionId.."-"..("%03d"):format(snap.sequence+1))
        end
        pcall(function()
            V9.profFinishScan(scanId,{records=snap.total,enumerated=enumeratedCount})
            if snap.v9 then snap.v9.performance=V9.profileReport(masterDb) end
        end)
        table.insert(histories,1,snap)
        local retained=snap.total
        for i=2,#histories do retained=retained+histories[i].total end
        while #histories>1 and (#histories>MAX_HISTORY or retained>HISTORY_RECORD_BUDGET) do
            local old=table.remove(histories)
            retained=retained-old.total
            log("WARN","Giai phong lich su #"..old.sequence.." do gioi han lich su/bo nho; file da xuat khong bi xoa.")
        end
        selectedIndex=1
        busy=false
        pcall(RUM.V11.segEnd,"scan")
        scanBtn.Text="SCAN"
        summary.Text=("%d đối tượng"):format(snap.total)
        subtitle.Text=("Lần #%03d · %.1f giây · %d lỗi bản ghi"):format(snap.sequence,snap.durationSeconds,failed)
        renderHistory()
        setProgress(1,1)
        RUM.Scanner.setStage("idle");RUM.Scanner.stats.scans=RUM.Scanner.stats.scans+1
        pcall(RUM.Bus.emit,"scan:done",{sequence=snap.sequence,total=snap.total})
        log("INFO",("Lần #%d: %d bản ghi, %.1fs, %d Instance game, %d hệ thống."):format(snap.sequence,snap.total,snap.durationSeconds,gameCount,snap.total-gameCount))
        log("INFO",("Thuoc tinh: %d lan doc; %d ma hoa; %d nil; %d loi doc."):format(diag.propertyAttempts,diag.propertyEncoded,diag.propertyNil,diag.propertyErrors))
        diag.incremental=incStats
        if incOn then log("INFO",("Quet %s: doc thuoc tinh %d doi tuong, dung lai %d doi tuong on dinh."):format(incStats.mode,incStats.read,incStats.reused)) end
        local issues=diag.propertyErrors+diag.conversionErrors+diag.attributeErrors+diag.tagErrors+diag.recordErrors
        if issues>0 then
            log("WARN",("Lỗi bản ghi %d; thuộc tính %d; chuyển kiểu %d; attributes %d; tags %d."):format(diag.recordErrors,diag.propertyErrors,diag.conversionErrors,diag.attributeErrors,diag.tagErrors))
            for _,entry in ipairs(diag.samples) do log("DETAIL",entry.kind.." / "..entry.path.." / "..entry.field..": "..entry.message) end
        end
        updateStatus((issues>0 or observationErrors>0 or missingParents>0 or duplicateIds>0 or #rootErrors>0) and "Quét xong với cảnh báo. Mở Debug để xem chi tiết." or "Quét xong. Chọn TXT hoặc JSON để xuất một file.",failed>0)
        end,scannerTrace)
        if not outerOk and not closed then
            pcall(V9.profEnd)
            if activeRecorder then pcall(activeRecorder.stop) end
            busy=false
            scanBtn.Text="SCAN"
            RUM.Scanner.setStage("idle")
            log("ERROR","Scan stage="..stage..": "..tostring(outerError))
            updateStatus("Quét thất bại. Xem Debug.",true)
        end
    end)
end
on(scanBtn.MouseButton1Click,function()
    if V7.rec and V7.rec.active then updateStatus("Đang ghi liên tục. Bấm nút ■ để dừng ghi trước khi quét.",true);return end
    return scanOnce()
end)

-- V4.5: compact export is a projection, not a new collection mechanism.
-- Keep every non-visual record and its ancestor chain. Never deduplicate paths.
local COMPACT_VISUAL_CLASSES={Pose=true,Keyframe=true,Beam=true,Trail=true,
    ParticleEmitter=true,UIStroke=true,UICorner=true,UIGradient=true}
local function compactProjection(records,pause)
    local byId,keep={},{}
    local summary={policy="visual_projection_v1",originalRecords=#records,exportedRecords=0,
        omittedRecords=0,omittedByClass={},omittedByRoot={},retainedVisualAncestors=0,
        note="Full snapshot retained in session. Listed visual classes are counted instead of exported individually unless needed as ancestors of retained records. Summary and timeline references may refer to omitted records. No path-based deduplication."}
    for i,r in ipairs(records) do
        byId[r.instanceId]=r
        if pause and i%2000==0 then pause() end
    end
    for i,r in ipairs(records) do
        if not COMPACT_VISUAL_CLASSES[r.className] then
            local row=r
            while row and not keep[row.instanceId] do
                keep[row.instanceId]=true
                row=byId[row.parentId]
            end
        end
        if pause and i%2000==0 then pause() end
    end
    local out={}
    for i,r in ipairs(records) do
        if keep[r.instanceId] then
            out[#out+1]=r
            if COMPACT_VISUAL_CLASSES[r.className] then summary.retainedVisualAncestors=summary.retainedVisualAncestors+1 end
        else
            summary.omittedRecords=summary.omittedRecords+1
            summary.omittedByClass[r.className]=(summary.omittedByClass[r.className] or 0)+1
            summary.omittedByRoot[r.root]=(summary.omittedByRoot[r.root] or 0)+1
        end
        if pause and i%2000==0 then pause() end
    end
    summary.exportedRecords=#out
    summary.accountingBalanced=summary.originalRecords==summary.exportedRecords+summary.omittedRecords
    return out,summary
end

-- Broad structural categories only; counts are not verified gameplay rules.
local function buildCoverageAudit(snap)
    local a=snap.analysis or {}
    local runtime=a.runtime or {}
    local observation=snap.observation or {}
    local timeline=snap.eventTimeline or {}
    local watch=timeline.watched or {}
    local dropped=timeline.dropped or {}
    local eventCount=timeline.count or 0
    local changed=observation.changedAcrossSamples or 0
    local interactions=runtime.interactions or {}
    local audit={schema="RUM_COVERAGE_V1",classification="structural_only",
        structuralCategories=snap.categories or {},
        evidence={timelineStatus=timeline.status or "not_recorded",eventCount=eventCount,
            observedInteractions=interactions.interactionCount or 0,changedAcrossSamples=changed,
            sampleCount=#(observation.samples or {}),watchAttemptsSkipped=watch.skippedByWatchCap or 0,
            watchCounters=watch,droppedCounters=dropped,elapsedSeconds=timeline.elapsedSeconds,
            streamingEnabled=snap.streamingEnabled},
        missing={source=not (snap.sourceLayer and (snap.sourceLayer.analyzed or 0)>0),serverRules=true,remoteArguments=not (snap.communication and (snap.communication.callsRecorded or 0)>0),causalProof=true},
        structuralReadiness="inventory_only",behaviorReadiness="not_established",
        note="Counted categories and events are observations, not action recipes or causal evidence. Zero events does not prove inactivity. No new data collection. Advanced QA continues to require developer opt-in."}
    return audit
end

-- Quality audit is derived only from existing summaries, not new collection.
local function buildQualityReport(snap)
    local a=snap.analysis or {}
    local rt=a.runtime or {}
    local ev=rt.events or {}
    local tl=snap.eventTimeline or {}
    local visual=0
    for _,rows in ipairs({ev.addedByClass or {},ev.removedByClass or {}}) do
        for _,r in ipairs(rows) do
            if COMPACT_VISUAL_CLASSES[r.name] then visual=visual+(r.count or 0) end
        end
    end
    local count=tl.count or 0
    local interaction=(rt.interactions or {}).interactionCount or 0
    local changed=(snap.observation or {}).changedAcrossSamples or 0
    local dropped=tl.dropped or {}
    local capDrops=(dropped.byTotalLimit or 0)+(dropped.perInstanceLimit or 0)+(dropped.perClassLimit or 0)
    local issues={}
    local function issue(code) issues[#issues+1]=code end
    if count==0 then issue("NO_RECORDED_EVENTS") end
    if interaction==0 then issue("NO_RECORDED_INTERACTIONS") end
    if changed==0 then issue("NO_SAMPLED_CHANGES") end
    if capDrops>0 then issue("EVENT_CAP_REACHED") end
    if ((tl.watched or {}).skippedByWatchCap or 0)>0 then issue("WATCH_CAP_REACHED") end
    if snap.streamingEnabled then issue("STREAMING_LIMITED_SCOPE") end
    if ((snap.integrity or {}).detachedAtRead or 0)>0 then issue("DETACHED_RECORDS") end
    if (snap.errors or 0)>0 then issue("READ_ERRORS") end
    if count>0 and visual/count>=0.5 then issue("VISUAL_EVENTS_DOMINATE") end
    return {schema="RUM_REPORT_QUALITY_V1",recordedEvents=count,
        identifiedVisualAddRemoveEvents=visual,visualShareLowerBound=count>0 and visual/count or 0,
        unclassifiedOrOtherEvents=math.max(0,count-visual),capDropCounterSum=capDrops,
        recordedInteractions=interaction,sampledChanges=changed,issues=issues,
        inventoryCategories=snap.categories or {},
        recordIdentity="instanceId within scan; duplicate paths are not deduplicated",
        note="Visual count is a lower bound from capped class summaries. Other events are not necessarily gameplay. No causal claims, source or server logic."}
end
local function filenameFor(snap,extension,mode)
    local stamp=os.date("%Y%m%d_%H%M%S",snap.stamp)
    if snap.basicDiagnostics then
        return ("RUM_ClientDiagnostics_%s_SCAN%03d.%s"):format(stamp,snap.sequence,extension)
    end
    return ("RUM_GameplayScanner_%s_%s_SCAN%03d_V70_%s.%s"):
        format(tostring(game.PlaceId),stamp,snap.sequence,mode:upper(),extension)
end
local function reportHeader(snap)
    if snap.basicDiagnostics then
        return {schema="RUM_CLIENT_DIAGNOSTICS_V2",captureMode="local_ui_character_aggregate_only",
            scan={number=snap.sequence,timestamp=snap.stamp,time=snap.timeString,total=0},
            diagnostics=snap.basicDiagnostics,integrity=snap.integrity,
            note="No gameplay records collected. Basic diagnostics do not require QA."}
    end
    return {
        schema="RUM_GAMEPLAY_SCAN_V9_0",
        schemaVersion="9.0",
        session={sessionId=V7.sessionId,scanId=snap.scanId,scanNumber=snap.sequence,exportedAtUtc=os.date("!%Y-%m-%dT%H:%M:%SZ"),communicationScope="events/remotes recorded only between this scan's start and its end; earlier or later traffic is excluded"},
        testStatus={luauCompile="NOT_TESTED",deltaRuntime="NOT_TESTED",note="Static review only. Verify on an authorized test game before relying on any field."},
        scope="CLIENT_VISIBLE_ONLY",
        auditNotes={coverageDenominator="enumerated selected roots only, not entire client or game",rootAssignment="enumeration origin, not path text",observation="passive sampled state; read failures or streaming can cause absence; no causal attribution",sourceAnalysis="client scripts read via decompile only when the executor provides it (see sourceLogic.status); server scripts are never available; text-pattern heuristics, not AST",analysis="structural summaries computed from collected metadata; groupings are unverified labels",communicationAnalysis="remote inventory plus passive observation of FireServer/InvokeServer (needs hookmetamethod) and OnClientEvent; see communication.hook; never replayed",fieldCoverage="counts records with any captured fields; not a measure of all available properties"},
        captureMode="passive_inventory_and_local_state_deltas",
        note="Selected ordinary game roots plus local player data; all enumerated records retained except scanner UI and read failures. Basic media identifiers only. No asset contents or server-only data. Remote calls are observed passively when the executor supports it, never replayed.",
        captureBoundaries={
            roots=snap.rootStatus,
            serverOnly={status="not_collected",reason="Server-only instances are not replicated to clients."},
            scriptSource={status=snap.sourceLayer and snap.sourceLayer.status or "not_collected",reason="Chi LocalScript/ModuleScript/Script client doc duoc qua decompile; script server khong replicate. Dieu kien/cong thuc trich theo mau chu (heuristic)."},
            workspaceStreaming={status=snap.streamingStatus,enabled=snap.streamingEnabled,reason="Only currently replicated Workspace objects are visible; unobserved regions cannot be inferred."},
            otherPlayers={status="excluded_player_subtrees",reason="Only local player data is enumerated under Players. Replicated characters may appear in Workspace."},
            media={status="basic_metadata_only",reason="Selected readable IDs and attributes; no asset downloads or reconstruction."},
            eventTimeline={status=snap.eventTimeline and snap.eventTimeline.status or "not_recorded",reason="Local client signals in a bounded window; capped. Own interactions (prompt triggers, button and tool activations) are recorded with UI captions only. Remote calls are recorded separately and passively under communication. No keyboard/mouse logging or text-box content."},
            remoteArguments={status=snap.communication and snap.communication.status or "not_collected",reason="Ghi thu dong khi game tu goi Remote (hookmetamethod). Tham so co the chua du lieu rieng tu. Khong doc duoc hanh vi server."},
        },
        warnings={
            "Remote names/paths do not reveal parameters or server behavior.",
            "Instance IDs are unique within ONE scan, not across sessions.",
            "Same path can refer to multiple different Instances; use instanceId.",
            "RobloxCore, unrelated services and other Players subtrees are excluded; Workspace remains client-visible.",
            "Source client co the duoc kem theo (che do SRC FULL); ket qua khong phai code server.",
            "Remote args/phan hoi co the chua du lieu nhay cam (ten nguoi choi...). Kiem tra truoc khi chia se file.",
            "Lop 7 (dieu kien server) chi la SUY LUAN tu ket qua client quan sat duoc.",
        },
        game={placeId=game.PlaceId,gameId=game.GameId,streamingEnabled=snap.streamingEnabled,streamingReadStatus=snap.streamingStatus},
        scan={number=snap.sequence,timestamp=snap.stamp,time=snap.timeString,
            total=snap.total,gameObjects=snap.gameCount,readErrors=snap.errors,durationSeconds=snap.durationSeconds,readDiagnostics=snap.readDiagnostics},
        totals={byClass=snap.byClass,byRoot=snap.byRoot,byCategory=snap.categories},
        integrity=snap.integrity,
        qaEvidence=snap.qaEvidence,
        analysis=snap.analysis,
        layers=snap.layers,
        sourceLogic=snap.sourceLayer,
        communication=snap.communication,
        serverLink=snap.serverLink,
        scanModes=snap.modes,
        staticModel=snap.staticModel,
        mechanics=snap.mechanics,
        remoteInventory=snap.remoteInventory,
        masterMerge=snap.masterMerge,stateSeries=snap.stateSeries,mechanismAnalysis=snap.mechanismAnalysis,featureReadiness=snap.featureReadiness,missingData=snap.missingData,genre=snap.genre,
        v9Systems=snap.v9,
        unifiedReport=snap.unifiedReport,
        publishedDiagnostics=snap.publishedDiagnostics,
        observationSummary={mode=snap.observation.mode,format=snap.observation.format,transitions=snap.observation.transitions,changedAcrossSamples=snap.observation.changedAcrossSamples,scope=snap.observation.scope,limitations=snap.observation.limitations},
    }
end

-- JSON serializer: accepts only plain data produced by the scanner.
-- Invalid UTF-8 bytes are escaped individually (U+00xx); nonfinite numbers
-- become explicit strings. Counts are included in the export diagnostics.
local function makeJsonEncoder()
    local arrayKeys={playtestEvents=true,records=true,samples=true,transitions=true,baseline=true,changes=true,added=true,notObserved=true,rootErrors=true,tags=true,referenceIds=true,missingRoles=true,
        largestContainers=true,deepestObjects=true,topClasses=true,moduleContainers=true,nameGroups=true,
        duplicateNames=true,taggedModules=true,nestedUnderModule=true,volatileObjects=true,leaderstats=true,
        humanoids=true,remoteContainers=true,remotes=true,prompts=true,tools=true,screenGuis=true,buttons=true,
        valueContainers=true,attributeKeys=true,remoteTokens=true,valueTokens=true,toolTokens=true,
        promptTokens=true,featureClusters=true,
        events=true,highFrequencyObjects=true,busiestObjects=true,numericSeries=true,toggles=true,
        humanoidStateTransitions=true,attributeChanges=true,spawnedByClass=true,addedByClass=true,
        removedByClass=true,activityPerFiveSeconds=true,notObservedNow=true,notableAdded=true,
        notableNotObserved=true,classDelta=true,
        initialGuiState=true,panels=true,edges=true,interactions=true,bySource=true,followers=true,followedBy=true,
        clusters=true,spawnLocations=true,npcs=true,actionTexts=true,transientObjects=true,repeatedlyChanging=true,
        presentIn=true,scansUsed=true,sources=true,entries=true,limitations=true,changed=true,
        scripts=true,calls=true,conditions=true,formulas=true,requires=true,constants=true,hypotheses=true,notices=true,layers=true,sourceText=true,items=true,
        recentEvents=true,signatures=true,evidence=true,missing=true,timing=true,cooldownPatterns=true,remotesOutgoing=false,requireEdges=true,byArguments=true,
        objects=true,serverLinks=true,rawCalls=true,moduleCalls=true,hookedFunctions=true,callers=true,extraCoverage=true,byClass=true,rawIncoming=true,issues=true,scansMerged=true,files=true,series=true,points=true,segments=true,notObservedSample=true,topChanged=true,fields=true,recentChanges=true,positions=true,stateEffects=true,failureNotices=true,recentOutcomes=true,linkedCalls=true,reads=true,writes=true,topFolders=true,claims=true,contradictions=true,results=true,tracks=true,unlocks=true,milestones=true,upgrades=true,nodes=true,edgeList=true,detectedLoops=true,declaredLoops=true,resources=true,faucets=true,sinks=true,priceCatalog=true,rewardCatalog=true,conversions=true,markers=true,phases=true,sessions=true,perMinute=true,stages=true,reports=true,history=true,declared=true,auto=true,increaseLog=true,resets=true,levelKeys=true,xpKeys=true,questKeys=true,gameplayStateSample=true,buckets=true,topObjects=true,causes=true,uiActions=true,systemsSummary=true,missingInformation=true,questionsForDeveloper=true,timeline=true,chains=true,consistencyIssues=true,reasons=true,blockedBy=true,methods=false}
    local stats={invalidUtf8Bytes=0,nonFiniteNumbers=0,unsupportedValues=0}
    local escapes={['"']='\\"',['\\']='\\\\',['\b']='\\b',['\f']='\\f',['\n']='\\n',['\r']='\\r',['\t']='\\t'}
    local function quote(s)
        local function escapeAscii(t)
            return (t:gsub('[%z\1-\31"\\]',function(c)
                return escapes[c] or string.format('\\u%04x',string.byte(c))
            end))
        end
        if utf8.len(s) then return '"'..escapeAscii(s)..'"' end
        local out={'"'}
        local i=1
        local function cont(b) return b and b>=128 and b<=191 end
        while i<=#s do
            local a,b,c,d=s:byte(i,i+3)
            local n=0
            if a<128 then n=1
            elseif a>=194 and a<=223 and cont(b) then n=2
            elseif a>=224 and a<=239 and cont(b) and cont(c)
                and (a~=224 or b>=160) and (a~=237 or b<=159) then n=3
            elseif a>=240 and a<=244 and cont(b) and cont(c) and cont(d)
                and (a~=240 or b>=144) and (a~=244 or b<=143) then n=4 end
            if n==0 then
                out[#out+1]=string.format('\\u%04x',a)
                stats.invalidUtf8Bytes=stats.invalidUtf8Bytes+1
                i=i+1
            else
                out[#out+1]=escapeAscii(s:sub(i,i+n-1))
                i=i+n
            end
        end
        out[#out+1]='"'
        return table.concat(out)
    end
    local seen={}
    local function encode(v,field)
        local kind=type(v)
        if kind=='nil' then return 'null' end
        if kind=='boolean' then return v and 'true' or 'false' end
        if kind=='string' then return quote(v) end
        if kind=='number' then
            if v~=v or v==math.huge or v==-math.huge then
                stats.nonFiniteNumbers=stats.nonFiniteNumbers+1
                return quote(v~=v and 'NaN' or (v>0 and 'Infinity' or '-Infinity'))
            end
            return string.format('%.17g',v)
        end
        if kind~='table' or seen[v] then
            stats.unsupportedValues=stats.unsupportedValues+1
            return 'null'
        end
        seen[v]=true
        local count,max,allNumeric=0,0,true
        for k in pairs(v) do
            count=count+1
            if type(k)=='number' and k>=1 and k%1==0 then max=math.max(max,k)
            else allNumeric=false end
        end
        local out={}
        local array=allNumeric and max==count and (count>0 or arrayKeys[field]==true)
        if array then
            for i=1,count do out[i]=encode(v[i]) end
        else
            for k,item in pairs(v) do out[#out+1]=quote(tostring(k))..':'..encode(item,k) end
        end
        seen[v]=nil
        return (array and '[' or '{')..table.concat(out,',')..(array and ']' or '}')
    end
    return encode,stats
end

-- Write the existing observation schema incrementally. No additional capture.
-- Keep only a bounded batch of encoded observation rows in memory.
local function emitObservation(observation,encode,emit,pause)
    local metadata={}
    for k,v in pairs(observation) do if k~="samples" then metadata[k]=v end end
    local prefix=encode(metadata)
    emit(prefix:sub(1,-2)..(next(metadata) and "," or "")..'"samples":[')
    local arrayFields={baseline=true,changes=true,added=true,notObserved=true}
    local arrayOrder={"baseline","changes","added","notObserved"}
    for i,sample in ipairs(observation.samples or {}) do
        local fields={}
        for k,v in pairs(sample) do if not arrayFields[k] then fields[k]=v end end
        local prefix=encode(fields)
        if prefix=="{}" then prefix="{" else prefix=prefix:sub(1,-2) end
        emit((i==1 and "" or ",")..prefix)
        local needsComma=next(fields)~=nil
        for _,key in ipairs(arrayOrder) do
            local rows=sample[key]
            if rows~=nil then
                emit((needsComma and "," or "")..encode(key)..":[")
                needsComma=true
                local batch,bytes={},0
                for j,row in ipairs(rows) do
                    local encoded=(j==1 and "" or ",")..encode(row)
                    batch[#batch+1]=encoded;bytes=bytes+#encoded
                    if #batch>=350 or bytes>=256*1024 then
                        emit(table.concat(batch));batch={};bytes=0
                        if pause then pause() end
                    end
                end
                if #batch>0 then emit(table.concat(batch)) end
                emit("]")
            end
        end
        emit("}")
        if pause then pause() end
    end
    emit("]}")
end

local function saveAsSingleFile(snap,ext,mode)
    if not snap.basicDiagnostics then pcall(V7.refresh,snap) end
    mode=mode=="compact" and "compact" or "full"
    if type(writefile)~="function" then
        return false,"Delta/executor khong ho tro writefile; khong the tao file."
    end
    local filename=RUM.Storage.exportPath(filenameFor(snap,ext,mode))
    if type(isfile)=="function" then
        local base=filename:sub(1,-(#ext+2))
        local suffix=1
        while isfile(filename) do
            filename=base..("_R%03d."):format(suffix)..ext
            suffix=suffix+1
        end
    end
    local canAppend=type(appendfile)=="function"
    local header=reportHeader(snap)
    updateStatus("Dang chuan bi xuat "..mode:upper().."...")
    local exportRecords=snap.records or {}
    local projection={policy="full_inventory_v1",originalRecords=#exportRecords,
        exportedRecords=#exportRecords,omittedRecords=0,accountingBalanced=true,
        note="All records in the collected snapshot, not all objects or logic in the game."}
    if mode=="compact" then
        exportRecords,projection=compactProjection(exportRecords,function()
            if closed then error("Export cancelled") end
            task.wait()
        end)
    end
    local exportTotal=#exportRecords
    header.exportProjection=projection
    header.coverageAudit=buildCoverageAudit(snap)
    header.reportQuality=buildQualityReport(snap)
    header.exportMode=mode
    header.note="Passive inventory; scan totals describe the full collected snapshot, exportedRecords describes the selected projection. No source, server-only data or network interception."
    local jsonEncode,diagnostics=makeJsonEncoder()
    local function makeTxtHeader()
        if snap.basicDiagnostics then
            return "RUM CLIENT DIAGNOSTICS | NO GAMEPLAY RECORDS\n"..jsonEncode(header).."\n"
        end
        local out={
            "RUM GAME SCANNER | "..mode:upper().." TXT FILE",
            "Report quality: "..jsonEncode(header.reportQuality),
            "Export projection: "..jsonEncode(projection),
            "Coverage audit: "..jsonEncode(header.coverageAudit),
            "Selected game roots and local passive observation; no server-only data or Luau source",
            "PlaceId: "..tostring(game.PlaceId),
            "GameId: "..tostring(game.GameId),
            "Scan: #"..tostring(snap.sequence).."  "..snap.timeString,
            "Total: "..snap.total.."  ClientGame: "..snap.gameCount.."  ReadErrors: "..snap.errors,
            ("Remote: %d | Script: %d | Module: %d | GUI: %d | Value: %d"):
                format(snap.categories.Remote,snap.categories.Script,snap.categories.Module,
                    snap.categories.GUI,snap.categories.Value),
            "Format: [InstanceID; ParentID] [ClassName] Path | scope | depth | children | properties | attributes | tags",
            "Duplicate paths are possible. InstanceID is the key within this scan.",
            "CaptureBoundaries: "..jsonEncode(header.captureBoundaries),
            "ReadDiagnostics: "..jsonEncode(snap.readDiagnostics or {}),
            "Integrity: "..jsonEncode(snap.integrity or {}),
            "Observation format: baseline_then_deltas",
            "Observation mode: "..tostring(snap.observation.mode),
            "QA Evidence: "..jsonEncode(snap.qaEvidence or {}),
            "Unified QA Report: "..jsonEncode(snap.unifiedReport or {}),
            "Published QA Diagnostics: "..jsonEncode(snap.publishedDiagnostics or {}),
            "Analysis (explorer/modules/runtime/gameplay): "..jsonEncode(snap.analysis or {}),
            "LAYERS (7 lop + Remote Inventory): "..jsonEncode(snap.layers or {}),
            "SOURCE_LOGIC: "..jsonEncode(snap.sourceLayer or {}),
            "COMMUNICATION: "..jsonEncode(snap.communication or {}),
            "SERVER_LINK (suy luan): "..jsonEncode(snap.serverLink or {}),
            "SCAN_MODES (Static / Dynamic / Game Rules): "..jsonEncode(snap.modes or {}),
            "STATIC_MODEL (require graph, config, call sites, cross-checks): "..jsonEncode(snap.staticModel or {}),
            "MECHANICS (the co che tu bang chung quan sat): "..jsonEncode(snap.mechanics or {}),
            "REMOTE_INVENTORY: "..jsonEncode(snap.remoteInventory or {}),
            "MECHANISMS (50 danh muc, 20 truong): "..jsonEncode(snap.mechanismAnalysis or {}),
            "FEATURE_READINESS (A-E): "..jsonEncode(snap.featureReadiness or {}),
            "MISSING_DATA: "..jsonEncode(snap.missingData or {}),
            "GENRE: "..jsonEncode(snap.genre or {}),
            "STATE_SERIES (chuoi thoi gian gia tri so): "..jsonEncode(snap.stateSeries or {}),
            "V9_SYSTEMS (12 he thong chuyen sau: state machine, dependency, evidence, playtest, economy, progression, loops, rules, filter, profiler, master v2): "..jsonEncode(snap.v9 or {}),
            "Property coverage measures attempted allowlisted reads, not all Roblox properties.",
            "StreamingEnabled: "..tostring(snap.streamingEnabled).." ("..tostring(snap.streamingStatus)..")",
            string.rep("=",65),
        }
        return table.concat(out,"\n").."\n"
    end
    local function txtLine(r)
        local function plainField(v)
            if not utf8.len(v) or v:find("[%z\1-\31]") then return jsonEncode(v) end
            return v
        end
        local parts={("[%s;%s] [%s] %s | scope=%s"):
            format(r.instanceId,r.parentId,plainField(r.className),plainField(r.path),r.scope)}
        parts[#parts+1]="depth="..tostring(r.depth or 0)
        if r.childCount then parts[#parts+1]="children="..tostring(r.childCount) end
        if r.worldPosition then parts[#parts+1]="worldPosition="..jsonEncode(r.worldPosition) end
        if r.npc then parts[#parts+1]="npc=true" end
        if r.properties then parts[#parts+1]="properties="..jsonEncode(r.properties) end
        if r.attributes then parts[#parts+1]="attributes="..jsonEncode(r.attributes) end
        if r.tags then parts[#parts+1]="tags="..jsonEncode(r.tags) end
        return table.concat(parts," | ").."\n"
    end
    local stage="prepare"
    local written,expectedBytes=0,0
    local verification="not_available"
    local maxVerifiedBytes=(mode=="full" and 96 or 32)*1024*1024
    local ok,err=pcall(function()
        local chunks={}
        local started=false
        local function emit(data)
            stage="write at record "..written
            expectedBytes=expectedBytes+#data
            if expectedBytes>maxVerifiedBytes then error(mode:upper().." report exceeds "..(maxVerifiedBytes/1024/1024).." MiB safety budget; no complete export claimed") end
            if canAppend then
                if not started then RUM.Storage.writeStrict(filename,data);started=true
                else RUM.Storage.appendStrict(filename,data) end
            else
                chunks[#chunks+1]=data
            end
        end
        stage="encode header"
        if ext=="txt" then emit(makeTxtHeader())
        else
            local encoded=jsonEncode(header)
            emit(encoded:sub(1,-2)..',"records":[')
        end
        local batch={}
        for i,r in ipairs(exportRecords) do
            if closed then error("Export cancelled") end
            stage="encode record "..i
            if ext=="txt" then batch[#batch+1]=txtLine(r)
            else batch[#batch+1]=(i==1 and "" or ",")..jsonEncode(r) end
            if #batch>=350 or i==exportTotal then
                written=i
                emit(table.concat(batch))
                batch={}
                setProgress(i,exportTotal)
                updateStatus(("%s %d/%d..."):format(ext:upper(),i,exportTotal))
                task.wait()
            end
        end
        if written~=exportTotal then error("Record count mismatch") end
        updateStatus("Dang xuat du lieu quan sat...")
        local function pauseTimeline()
            if closed then error("Export cancelled") end
            task.wait()
        end
        if ext=="txt" then
            emit("\nOBSERVATION: ")
            emitObservation(snap.observation,jsonEncode,emit,pauseTimeline)
            emit("\nEVENT_TIMELINE: "..jsonEncode(snap.eventTimeline or {status="not_recorded"}))
            emit("\nCOMPARISON: "..jsonEncode(snap.comparison or {status="not_available"}))
            emit("\nSTABILITY: "..jsonEncode(snap.stability or {status="not_available"}))
            if mode=="full" then
                emit("\nSOURCE_TEXT:\n")
                V7.emitSourceText(snap.sourceTexts,emit,pauseTimeline,false,jsonEncode)
            end
            emit("\nINTEGRITY: "..jsonEncode(snap.integrity).."\nEXPORT_DIAGNOSTICS: "..jsonEncode(diagnostics).."\nEND OF REPORT\n")
        else
            emit('],"observation":')
            emitObservation(snap.observation,jsonEncode,emit,pauseTimeline)
            emit(',"eventTimeline":'..jsonEncode(snap.eventTimeline or {status="not_recorded"}))
            emit(',"comparison":'..jsonEncode(snap.comparison or {status="not_available"}))
            emit(',"stability":'..jsonEncode(snap.stability or {status="not_available"}))
            if mode=="full" then
                emit(',"sourceText":[')
                V7.emitSourceText(snap.sourceTexts,emit,pauseTimeline,true,jsonEncode)
                emit(']')
            end
            emit(',"exportDiagnostics":'..jsonEncode(diagnostics)..',"exportedRecords":'..written..'}')
        end
        if not canAppend then
            stage="write complete file"
            RUM.Storage.writeStrict(filename,table.concat(chunks))
        end
        stage="verify file"
        if type(isfile)=="function" and not isfile(filename) then error("File not found after writing") end
        -- Avoid rereading huge exports on a memory-constrained client.
        if type(readfile)=="function" then
            local data=readfile(filename)
            if type(data)~="string" or #data~=expectedBytes then error("Export byte count mismatch") end
            if ext=="json" then
                local footer='"exportedRecords":'..written..'}'
                if data:sub(-#footer)~=footer then error("Incomplete JSON footer") end
            elseif data:sub(-14)~="END OF REPORT\n" then error("Incomplete TXT footer") end
            verification="size_and_footer_checked"
        elseif type(isfile)=="function" then verification="existence_only" end
    end)
    if not ok then
        -- A failed append can leave an incomplete file. Remove it if supported.
        local removed=false
        if type(delfile)=="function" then
            local removedOk,result=pcall(delfile,filename)
            removed=removedOk and result~=false
            if removed and type(isfile)=="function" then
                local checked,exists=pcall(isfile,filename)
                removed=checked and not exists
            end
        end
        return false,"Loi xuat ("..stage.."): "..tostring(err)..(removed and "" or "; file co the chua hoan chinh: "..filename)
    end
    diagnostics.expectedBytes=expectedBytes
    diagnostics.verification=verification
    diagnostics.exportedRecords=exportTotal
    diagnostics.omittedRecords=projection.omittedRecords
    return true,filename,diagnostics
end
local function exportNow(ext)
    if busy or closed then return end
    local snap=histories[selectedIndex]
    if not snap then log("WARN","Chưa có lần quét nào để xuất.");updateStatus("Chưa có lần quét nào để xuất.",true);return end
    busy=true
    setProgress(0,1)
    log("INFO","Xuất "..ext:upper().." lần #"..snap.sequence.."; một file.")
    scanBtn.Text="ĐANG XUẤT..."
    updateStatus("Dang xuat "..ext:upper().." tu lan #"..snap.sequence.." thanh 1 file...")
    task.spawn(function()
        local exportStarted=os.clock()
        local callOk,ok,path,diagnostics=xpcall(function() return saveAsSingleFile(snap,ext,exportMode) end,scannerTrace)
        if not callOk then path=tostring(ok);ok=false end
        if closed then return end
        busy=false
        scanBtn.Text="SCAN"
        log("INFO",("Export result: %s; elapsed=%.2fs"):format(tostring(ok),os.clock()-exportStarted))
        if ok then
            lastSaved=path
            RUM.Scanner.stats.filesOk=RUM.Scanner.stats.filesOk+1
            pcall(V9.profReport,"single_"..ext.."_"..exportMode,diagnostics and diagnostics.expectedBytes,1)
            setProgress(1,1)
            log("INFO","Đã ghi file: "..path)
            if diagnostics then log("INFO",("%s: %d records; %d visual records summarized."):format(exportMode:upper(),diagnostics.exportedRecords,diagnostics.omittedRecords)) end
            if diagnostics then
                log(diagnostics.verification=="size_and_footer_checked" and "INFO" or "WARN",("File: %d bytes; %s"):format(diagnostics.expectedBytes,diagnostics.verification))
            end
            if diagnostics then
                local n=diagnostics.invalidUtf8Bytes+diagnostics.nonFiniteNumbers+diagnostics.unsupportedValues
                log(n>0 and "WARN" or "INFO",("Mã hóa: UTF-8 lỗi %d; số đặc biệt %d; giá trị không hỗ trợ %d."):format(diagnostics.invalidUtf8Bytes,diagnostics.nonFiniteNumbers,diagnostics.unsupportedValues))
            end
            updateStatus((diagnostics and diagnostics.verification=="size_and_footer_checked" and "Đã xuất, kiểm tra kích thước/đuôi: " or "Đã ghi (chưa kiểm tra toàn file): ")..path)
        else
            log("ERROR",path)
            updateStatus("Xuất thất bại. Xem Debug.",true)
        end
    end)
end
do
    local function exportScan(ext)
        return function()
            if busy or closed then return false,"đang bận" end
            if not histories[selectedIndex] then return false,"chưa có lần quét (bấm SCAN)" end
            local before=RUM.Scanner.stats.filesOk
            exportNow(ext)
            while busy and not closed do task.wait(0.2) end
            if RUM.Scanner.stats.filesOk>before then return true,tostring(lastSaved) end
            return false,"xuất thất bại (xem Debug)"
        end
    end
    RUM.Scanner.exporter("scan_json","Bản quét đã chọn — JSON",exportScan("json"),true,10)
    RUM.Scanner.exporter("scan_txt","Bản quét đã chọn — TXT",exportScan("txt"),false,20)
end

-- EXPORT ALL: only already-retained RUM reports, using the original exporters.
-- No new collection, external tool access, or permission changes.
do
    local function exportMaster()
        local latest=histories[1]
        if not latest or #masterDb.scans==0 then error("Chua co du lieu Master") end
        local encode,encDiag=makeJsonEncoder()
        local sess=tostring(V7.sessionId)
        local base=("RUM_MASTER_%s_%s"):format(tostring(game.PlaceId),sess)
        local files={}
        local unverified=0
        local function write(name,tbl)
            name=RUM.Storage.exportPath(name)
            local bytes=encode(tbl)
            RUM.Storage.writeStrict(name,bytes)
            local verification="written_not_checked"
            if type(readfile)=="function" then
                local data=readfile(name)
                if type(data)~="string" or #data~=#bytes then error("Readback mismatch: "..name) end
                verification="size_checked"
            elseif type(isfile)=="function" then
                if not isfile(name) then error("File missing after write: "..name) end
                verification="existence_only"
            end
            if verification~="size_checked" then unverified=unverified+1 end
            files[#files+1]={file=name,bytes=#bytes,verification=verification}
        end
        local function removeIfExists(name)
            name=RUM.Storage.exportPath(name)
            if type(isfile)=="function" and type(delfile)=="function" and isfile(name) then pcall(delfile,name) end
        end
        local function partName(id,i,parts)
            if parts>1 then return base.."_"..id..("_P%03d"):format(i)..".json" end
            return base.."_"..id..".json"
        end
        local cats=MDB.categories(masterDb)
        local totalSteps=8
        for _,c in ipairs(cats) do totalSteps=totalSteps+c.parts end
        local step=0
        local function tick() step=step+1;setProgress(step,totalSteps);updateStatus(("Export Master %d/%d..."):format(step,totalSteps));task.wait() end
        local meta=function(id,i,parts) return {schema="RUM_MASTER_"..id.."_V1",sessionId=sess,category=id,part=i,parts=parts,scansMerged=#masterDb.scans} end
        local issues=MDB.integrity(masterDb,latest)
        -- 01
        do
            local okH,hdr=pcall(reportHeader,latest)
            local info=meta("01_GAME_INFO",1,1)
            info.placeId=game.PlaceId;info.gameId=game.GameId
            info.latestScan={scanId=latest.scanId,sequence=latest.sequence,total=latest.total,gameCount=latest.gameCount,errors=latest.errors,
                streamingEnabled=latest.streamingEnabled,streamingStatus=latest.streamingStatus,timeString=latest.timeString,categories=latest.categories}
            if okH and type(hdr)=="table" then info.captureBoundaries=hdr.captureBoundaries;info.session=hdr.session end
            info.readDiagnostics=latest.readDiagnostics;info.integrity=latest.integrity
            write(base.."_01_GAME_INFO.json",info);tick()
        end
        for _,c in ipairs(cats) do
            if closed then return end
            for i=1,c.parts do
                local data=c.build(i)
                local m=meta(c.id,i,c.parts)
                for k,v in pairs(m) do data[k]=v end
                write(partName(c.id,i,c.parts),data)
                tick()
            end
            -- xoa phan thua tu lan xuat truoc (tranh file cu lan voi file moi)
            local k=(c.parts>1) and (c.parts+1) or 1
            while type(isfile)=="function" and isfile(RUM.Storage.exportPath(partName(c.id,k,k+1))) and k<1000 do removeIfExists(partName(c.id,k,k+1));k=k+1 end
            if c.parts>1 then removeIfExists(base.."_"..c.id..".json") end
        end
        do
            local m=meta("07_VALIDATION",1,1)
            m.basis="latest_scan_only";m.latestScanId=latest.scanId
            m.ruleValidation=latest.communication and latest.communication.ruleValidation
            m.mechanics=latest.mechanics;m.staticModel=latest.staticModel
            write(base.."_07_VALIDATION.json",m);tick()
        end
        do
            local tail={}
            for i=math.max(1,#logs-299),#logs do
                local e=logs[i]
                tail[#tail+1]={id=e.id,time=e.time,level=e.level,message=tostring(e.message):gsub("[%z\1-\8\11-\12\14-\31]","?")}
            end
            local m=meta("09_DEBUG",1,1)
            m.issues=issues;m.counters=masterDb.counters;m.mergeLog=masterDb.scans;m.logTail=tail
            write(base.."_09_DEBUG.json",m);tick()
        end
        do
            if not V9.last then pcall(V9.analyzeAll,masterDb,latest,function() task.wait() end) end
            local m=meta("10_V9_SYSTEMS",1,1)
            local v9c={}
            for k,v in pairs(V9.last or {}) do if k~="unified" then v9c[k]=v end end   -- 'unified' co file rieng (13), khong ghi hai lan
            v9c.unifiedFile=base.."_13_UNIFIED_REPORT.json"
            m.v9=v9c
            write(base.."_10_V9_SYSTEMS.json",m);tick()
            local h=meta("11_DB_HISTORY",1,1)
            h.dbV2=V9.dbHistoryExport(masterDb)
            write(base.."_11_DB_HISTORY.json",h);tick()
            local okR,ai=pcall(V9.buildAIReport,masterDb,latest)
            if okR and type(ai)=="table" then
                local am=meta("12_AI_REPORT",1,1)
                am.aiReport=ai
                write(base.."_12_AI_REPORT.json",am)
                local okM,md=pcall(V9.renderAIMarkdown,ai)
                if okM then
                    local mdName=RUM.Storage.exportPath(base.."_12_AI_REPORT.md")
                    RUM.Storage.writeStrict(mdName,md)
                    files[#files+1]={file=mdName,bytes=#md,verification="written_not_checked"}
                    unverified=unverified+1
                end
            else
                log("ERROR","AI report: "..tostring(ai))
            end
            tick()
        end
        do
            local u=V9.last and V9.last.unified
            if u then
                local um=meta("13_UNIFIED_REPORT",1,1)
                um.report=RUM.Unify.merge(u,V10 and V10.knowledge and V10.knowledge.latest)
                write(base.."_13_UNIFIED_REPORT.json",um);tick()
            end
        end
        local manifest={schema="RUM_MASTER_EXPORT_V1",sessionId=sess,placeId=game.PlaceId,exportedAtUtc=os.date("!%Y-%m-%dT%H:%M:%SZ"),
            container="loose_files_not_zip",
            overwritePolicy="Ten file co dinh theo session: xuat lai se ghi de, khong tao ban trung. Phan thua cua lan xuat truoc duoc xoa neu executor co delfile.",
            scansMerged=(function() local t={};for i,s in ipairs(masterDb.scans) do t[i]=s.scanId end;return t end)(),
            counters=masterDb.counters,issuesSummary=(function() local t={error=0,warn=0,info=0};for _,i in ipairs(issues) do t[i.severity]=(t[i.severity] or 0)+1 end;return t end)(),
            testStatus={luauCompile="NOT_TESTED",deltaRuntime="NOT_TESTED"},
            liveRemoteLog={file=V7.modlog.liveFile,enabled=V7.modlog.liveReady,note="File text ghi truc tiep tung dong (>> client->server, << server->client, .. tra cuu module); khong nam trong files[] vi ghi lien tuc, khong phai xuat 1 lan."},
            notes={"Du lieu hop nhat tu moi lan quet; khong luu lai ban quet trung.",
                "Diem coverage trong bao cao tung lan quet do pham vi doc duoc (allowlist), khong phai do bao phu game.",
                "Co che/the loai la goi y tu bang chung quan sat; chua xac minh. Logic server khong doc duoc tu client.",
                "Tham so/phan hoi Remote co the chua du lieu nguoi choi; kiem tra truoc khi chia se.",
                "04d_EXTRA_COVERAGE: Instance nil-parent / module da nap / script ngoai cay quet; chi metadata, tuy executor ho tro (xem status).",
                "04e_PLAYTEST_EVENTS: su kien ghi lien tuc luc playtest (nut REC). Remote tho (04b) duoc gop khi dung ghi; 04_COMMUNICATION (tong hop theo remote) chi cap nhat khi quet.",
                "10_V9_SYSTEMS: 12 he thong chuyen sau (FACT/HYPOTHESIS/VERIFIED; PASS/FAIL/NO DATA/BLOCKED/UNVERIFIABLE). 11_DB_HISTORY: lich su version Master V2 + kiem tra nhat quan. 12_AI_REPORT (.json + .md): bao cao toi uu cho AI."},
            files=files,exportDiagnostics=encDiag}
        manifest.status=unverified>0 and "written_not_fully_checked" or "all_written_size_checked"
        manifest.selfFile=RUM.Storage.exportPath(base.."_00_MANIFEST.json")
        manifest.selfNote="Manifest khong liet ke chinh no trong files."
        write(base.."_00_MANIFEST.json",manifest)
        tick()
        lastSaved=RUM.Storage.exportPath(base.."_00_MANIFEST.json")
        do
            local tb=0
            for _,f in ipairs(files) do tb=tb+(f.bytes or 0) end
            pcall(V9.profReport,"master_export",tb,#files+1)
        end
        log("INFO",("Export Master: %d file (%s), %d canh bao nhat quan."):format(#files,manifest.status,#issues))
        updateStatus(("Export Master: %d file; %s. Xem %s"):format(#files,manifest.status,lastSaved),unverified>0)
    end
    RUM.Scanner.exporter("master","Master Database (toàn bộ, nhiều file)",function()
        if busy or closed then return false,"đang bận" end
        if #masterDb.scans==0 then return false,"chưa có dữ liệu Master (bấm SCAN)" end
        if type(writefile)~="function" then return false,"executor không có writefile" end
        busy=true
        scanBtn.Text="ĐANG XUẤT..."
        local good,err=xpcall(exportMaster,scannerTrace)
        busy=false
        if not closed then scanBtn.Text="SCAN" end
        if not good then
            log("ERROR","Export Master: "..tostring(err))
            updateStatus("Export Master lỗi. Xem Debug; các file đã ghi vẫn được giữ.",true)
            return false,tostring(err)
        end
        RUM.Scanner.stats.filesOk=RUM.Scanner.stats.filesOk+1
        return true,tostring(lastSaved)
    end,true,30)
end


-- Ghi lien tuc luc playtest: bat/tat bang nut REC (con cua winBtn nen tu an o tab Debug). Chi doc, khong quet cay Instance.
do
    local rec={active=false}
    V7.rec=rec
    local recBtn=button(scanPanel,"● REC",UDim2.new(1,-188,0,12),UDim2.fromOffset(84,40),PALETTE.blue)
    recBtn.TextSize=12
    recBtn.Name="PlaytestRecord"
    local fsBtn=button(scanPanel,"FULL SCAN",UDim2.new(1,-480,0,12),UDim2.fromOffset(92,40),PALETTE.amber)
    fsBtn.TextSize=12
    fsBtn.Name="FullScan"
    local function fmt(sec) sec=math.floor(sec or 0) return ("%02d:%02d"):format(math.floor(sec/60),sec%60) end
    local function stopRec(onDone)
        local r=rec.recorder
        if not r then return end
        rec.recorder=nil;rec.active=false;rec.finalizing=true
        pcall(RUM.V11.segEnd,"rec")
        recBtn.Text="● REC";recBtn.BackgroundColor3=PALETTE.blue
        local okF,seg=pcall(r.finish)
        local addedEvents=0
        local msg
        if okF and type(seg)=="table" then
            seg.startedAtUnix=r.startedAtUnix
            local okM,rep=pcall(MDB.mergePlaytest,masterDb,seg)
            if okM and type(rep)=="table" and not rep.skipped then
                addedEvents=tonumber(rep.events) or 0
                local okP,sess=pcall(V9.ptStop,seg,rep,masterDb)
                if okP and type(sess)=="table" then
                    log("INFO",("Phien \"%s\": %d moc, %d pha, bo sot %d (%.1f%%)."):format(sess.sessionName,#sess.markers,#sess.phases,sess.missedEvents.total,(sess.missedEvents.dropRate or 0)*100))
                elseif not okP then log("ERROR","V9 playtest: "..tostring(sess)) end
            end
            if okM and type(rep)=="table" and not rep.skipped then
                msg=("Ghi liên tục: %d sự kiện (%s), segment #%d."):format(rep.events,fmt(seg.elapsedSeconds),rep.segment)
                if (rep.omitted or 0)>0 then msg=msg..(" Vượt trần Master, bỏ %d sự kiện."):format(rep.omitted) end
            else
                msg="Ghi liên tục: không gộp được vào Master ("..tostring(okM and type(rep)=="table" and rep.reason or rep)..")."
            end
        else
            msg="Ghi liên tục: lỗi khi kết thúc ("..tostring(seg)..")."
        end
        local okL,repL=pcall(MDB.mergeLiveRaw,masterDb,V7.comm)
        if okL and type(repL)=="table" then msg=msg..(" Remote thô gộp thêm: %d."):format(repL.added or 0) end
        V9.playtest.current=nil
        pcall(V9.dbAfterMerge,masterDb,{scanId=V7.comm.scanId},nil,"playtest_merge")
        V7.setRawCap(1200)
        pcall(RUM.Bus.emit,"playtest:stop",{
            totalEvents=(masterDb.playtest and masterDb.playtest.totalEvents) or 0,
            addedEvents=addedEvents})
        log("INFO",msg);updateStatus(msg)
        -- du lieu REC la nguon cua tuong quan/phan tich sau: cho ghi het, doc lai tep de xac minh, ghep du lieu dia, roi tu phan tich lai
        task.spawn(function()
            if closed then rec.finalizing=false;return end
            local okFin,fin=pcall(function() return V7.finishRecording(function() task.wait() end,V9.allCalls(masterDb)) end)
            if not okFin then fin={status="UNVERIFIED",reasons={{code="verify_error",detail=tostring(fin):sub(1,100)}}} end
            if closed then rec.finalizing=false;return end
            local vtxt="Xác minh ghi: "..tostring(fin.status)..(fin.status~="VERIFIED" and fin.reasons and fin.reasons[1] and (" ("..tostring(fin.reasons[1].detail)..")") or "")..". "
            log(fin.status=="VERIFIED" and "INFO" or "WARN",vtxt)
            if busy then
                rec.finalizing=false
                updateStatus(msg.." "..vtxt.."Đang bận: chưa tự phân tích.",fin.status~="VERIFIED")
                if onDone then pcall(onDone,{analysis=false,verify=fin,msg=msg,skipped="busy"}) end
                return
            end
            busy=true
            RUM.Scanner.setStage("analysis after REC")
            local okA,res=xpcall(function() return V9.analyzeAll(masterDb,histories[1],function() task.wait() end) end,scannerTrace)
            busy=false
            RUM.Scanner.setStage("idle")
            if closed then rec.finalizing=false;return end
            if okA then
                pcall(RUM.Bus.emit,"analysis:done",res)
                log("INFO","Tự phân tích sau REC: xong.")
                updateStatus(msg.." Đã tự phân tích lại. "..vtxt,fin.status~="VERIFIED")
            else
                log("ERROR","Tự phân tích sau REC: "..tostring(res))
                updateStatus("Phân tích sau REC lỗi. Xem Debug.",true)
            end
            rec.finalizing=false
            if onDone then pcall(onDone,{analysis=okA,verify=fin,msg=msg,err=(not okA) and tostring(res):sub(1,100) or nil}) end
        end)
    end
    local function startRec()
        if busy or rec.finalizing or RUM.V11.exporting or RUM.V11.testsRunning then updateStatus("Đang bận. Chờ tác vụ kết thúc.",true);return end
        local ids=setmetatable({},{__mode="k"})
        local nextId=0
        local function idFor(inst)
            if not inst or inst==game then return "ROOT" end
            local v=ids[inst]
            if not v then nextId=nextId+1;v="P"..nextId;ids[inst]=v end
            return v
        end
        local okR,r=pcall(startEventRecorder,idFor,qaMode(),{continuous=true})
        if not okR or type(r)~="table" then
            log("ERROR","Ghi liên tục: "..tostring(r));updateStatus("Không bật được ghi liên tục. Xem Debug.",true);return
        end
        rec.recorder=r;rec.active=true
        pcall(RUM.V11.segStart,"rec")
        pcall(V9.ptStart,r,V9.sessionNameProvider and V9.sessionNameProvider() or nil)
        V7.setRawCap(8000)
        recBtn.BackgroundColor3=PALETTE.red
        log("INFO","Ghi liên tục: BẬT. Tối đa 40000 sự kiện/segment; giới hạn theo đối tượng/lớp tính theo phút.")
        task.spawn(function()
            local n=0
            while rec.active and rec.recorder==r and not closed do
                recBtn.Text="■ "..fmt(os.clock()-r.startedAt)
                n=n+1
                if n%5==1 then updateStatus(("Ghi liên tục %s: %d sự kiện. Chơi bình thường, bấm ■ để dừng."):format(fmt(os.clock()-r.startedAt),r.count())) end
                task.wait(1)
            end
        end)
    end
    -- FULL SCAN: mot nut bat dau (quet -> ghi gameplay), mot nut ket thuc (xac minh ghi -> phan tich -> bao cao)
    local fs={phase="idle",steps={}}
    V7.fs=fs
    local function fsStep(key,name,status,detail)
        for _,s in ipairs(fs.steps) do
            if s.key==key then s.name=name;s.status=status;s.detail=detail;return end
        end
        fs.steps[#fs.steps+1]={key=key,name=name,status=status,detail=detail}
    end
    local function fsRefresh()
        if UIX and UIX.render and UIX.render.obs then pcall(UIX.render.obs) end
    end
    local function fsFinish(info)
        info=info or {}
        local verify=info.verify
        fsStep("verify","Xác minh ghi (đọc lại tệp)",verify and verify.status=="VERIFIED" and "done" or "failed",verify and (verify.status..((verify.reasons and verify.reasons[1]) and (": "..tostring(verify.reasons[1].detail)) or "")) or "không chạy")
        fsStep("analysis","Tự phân tích",info.analysis and "done" or "failed",info.skipped and "bận, bỏ qua" or (info.err or ""))
        local u=V9.last and V9.last.unified
        local it=u and u.intel or {}
        local okR,text,complete=pcall(RUM.Intel.fullReport,{steps=fs.steps,verify=verify,disk=it.disk,intel=it,place=game.PlaceId,session=V7.sessionId,seconds=os.clock()-(fs.startedAt or os.clock())})
        local name=RUM.Storage.exportPath(("RUM_MASTER_%s_%s_FULLSCAN_REPORT.md"):format(tostring(game.PlaceId),tostring(V7.sessionId)))
        local okW,errW=false,"report_error"
        if okR then okW,errW=RUM.Storage.write(name,text,{verify=true}) else text=tostring(text) end
        fsStep("report","Tổng hợp báo cáo",okW and "done" or "failed",okW and name or tostring(errW))
        fs.phase="idle";fs.complete=(okR and complete and okW) and true or false;fs.reportFile=okW and name or nil;fs.reportText=okR and text or nil
        fsBtn.Text="FULL SCAN";fsBtn.BackgroundColor3=PALETTE.amber
        if fs.complete then updateStatus("FULL SCAN HOÀN TẤT. Báo cáo: "..name)
        else updateStatus("FULL SCAN xong nhưng CHƯA HOÀN TẤT/CHƯA XÁC MINH ("..tostring(verify and verify.status or "?").."). Xem thẻ FULL SCAN và báo cáo.",true) end
        log(fs.complete and "INFO" or "WARN","FULL SCAN: "..(fs.complete and "hoàn tất" or "chưa hoàn tất/chưa xác minh"))
        fsRefresh()
    end
    local function fsStop()
        if fs.phase~="recording" then return end
        fs.phase="finishing";fsBtn.Text="ĐANG TỔNG HỢP..."
        fsStep("rec","Ghi gameplay","done","đã dừng")
        fsStep("verify","Xác minh ghi (đọc lại tệp)","running","")
        fsRefresh()
        stopRec(function(info) pcall(fsFinish,info) end)
    end
    on(fsBtn.MouseButton1Click,function()
        if closed then return end
        if fs.phase=="recording" then fsStop();return end
        if fs.phase~="idle" then updateStatus("FULL SCAN đang chạy. Chờ bước hiện tại xong.",true);return end
        if rec.active then updateStatus("Đang REC thủ công. Bấm ■ để dừng trước khi FULL SCAN.",true);return end
        if busy then updateStatus("Đang quét/xuất. Chờ xong rồi bấm FULL SCAN.",true);return end
        fs.phase="scanning";fs.steps={};fs.complete=nil;fs.reportFile=nil;fs.startedAt=os.clock()
        fsBtn.Text="FULL: QUÉT...";fsBtn.BackgroundColor3=PALETTE.greenDark
        fsStep("scan","Quét","running","")
        fsRefresh()
        task.spawn(function()
            local seq0=histories[1] and histories[1].sequence or 0
            scanOnce()
            local t0=os.clock()
            while busy and not closed and os.clock()-t0<900 do task.wait(0.5) end
            if closed then return end
            local okS=histories[1] and histories[1].sequence>seq0
            fsStep("scan","Quét",okS and "done" or "failed",okS and (tostring(histories[1].total).." bản ghi") or "không tạo được lần quét mới; vẫn ghi gameplay")
            startRec()
            if not rec.active then
                fsStep("rec","Ghi gameplay","failed","không bật được ghi")
                fs.phase="idle";fs.complete=false
                fsBtn.Text="FULL SCAN";fsBtn.BackgroundColor3=PALETTE.amber
                fsRefresh()
                return
            end
            fs.phase="recording";fsBtn.Text="■ KẾT THÚC";fsBtn.BackgroundColor3=PALETTE.red
            fsStep("rec","Ghi gameplay","running","chơi bình thường, bấm ■ KẾT THÚC khi xong")
            updateStatus("FULL SCAN: đang ghi gameplay. Bấm ■ KẾT THÚC để xác minh, phân tích và lập báo cáo.")
            fsRefresh()
        end)
    end)
    on(recBtn.MouseButton1Click,function()
        if closed then return end
        if rec.active then
            if fs.phase=="recording" then fsStop() else stopRec() end
        else
            if fs.phase~="idle" then updateStatus("FULL SCAN đang chạy. Dùng nút FULL SCAN.",true);return end
            startRec()
        end
    end)
end

-- V8.1: tam dung chi ap dung cho quet Instance va phan tich co che (khong ap dung cho doc source/xuat file).
on(pauseBtn.MouseButton1Click,function()
    if closed or not busy then return end
    paused=not paused
    pauseBtn.Text=paused and "TIẾP TỤC" or "TẠM DỪNG"
    updateStatus(paused and "Đã tạm dừng (áp dụng cho quét Instance và phân tích cơ chế)." or "Tiếp tục.")
    log("INFO",paused and "Tạm dừng." or "Tiếp tục.")
end)

-- (Minimize/Restore da duoc tich hop chung voi Gate o phia tren)


