-- =====================================================================
-- RUM INTEL (V10.4): 7 nang luc phan tich bo sung, CHAY TRONG CUNG QUY TRINH SCAN, dung chung du lieu da thu thap.
--   plan (Adaptive)            : chon phuong phap/nguong theo the loai goi y + du lieu co san
--   anomalies (Anomaly)        : trang thai/hanh vi bat thuong trong Playtest (so am, ngoai le, nhay vot, dao dong, remote khong tac dung)
--   logic (Logic Intelligence) : quy tac/dieu kien/ngoai le tu dac ta duoc cap quyen (chuoi phu thuoc, xung dot, khong the dat, ngoai le)
--   cross (Cross-System)       : anh huong giua he thong qua khoa state dung chung / dieu kien an / cong thuc
--   evidence (Evidence)        : doi chieu nhieu nguon doc lap, phat hien nguon bat dong
--   rootCause (Root Cause)     : xep hang nguyen nhan co the cho mau thuan/rule loi/bat thuong/thieu du lieu
--   (Knowledge Evolution nam trong RUM.Unify ledger: dau van tay co che theo phien ban game)
-- Moi ket luan: quan sat phia client, nhan HYPOTHESIS; khong chung minh logic server.
-- =====================================================================
RUM.Intel=(function()
local IN={VERSION="1.0"}
local function lastSeg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
local function r2(n) return math.floor(n*100+0.5)/100 end
local function cap(list,n) local o={} for i=1,math.min(n,#list) do o[i]=list[i] end return o end
local function valid(c) return c.observed==true and not c.concurrentCalls end
local function median(t)
    local s={} for i,v in ipairs(t) do s[i]=v end
    table.sort(s)
    local n=#s
    if n==0 then return 0 end
    if n%2==1 then return s[(n+1)/2] end
    return (s[n/2]+s[n/2+1])/2
end

-- ---------- 1) Adaptive: ho so phuong phap theo the loai ----------
-- emphasis: phuong phap uu tien; stages: giai doan playtest uu tien khi xin them du lieu; z: nguong ngoai le (chat hon cho game kinh te)
IN.PROFILES={
    ["Simulator"]={emphasis={"economy","formulas","progression"},stages={"Cost","Reward","Duration"},z=3.5},
    ["Pet Simulator"]={emphasis={"economy","formulas","randomness"},stages={"Cost","Reward","Result"},z=3.5},
    ["Tycoon"]={emphasis={"economy","formulas","cooldowns"},stages={"Cost","Reward","Duration"},z=3.5},
    ["RPG/MMORPG"]={emphasis={"progression","combat","stateMachines"},stages={"Result","StateAfter","Failure"},z=4},
    ["Anime Fighting"]={emphasis={"combat","cooldowns","progression"},stages={"Failure","Duration","Result"},z=4},
    ["Dungeon"]={emphasis={"combat","stateMachines","cooldowns"},stages={"Failure","Result","StateAfter"},z=4},
    ["Farming"]={emphasis={"stateMachines","duration","economy"},stages={"Duration","StateAfter","Reward"},z=3.5},
    ["Survival"]={emphasis={"stateMachines","economy","crafting"},stages={"Input","Cost","StateAfter"},z=4},
    ["Racing"]={emphasis={"duration","progression"},stages={"Duration","Result"},z=4.5},
    ["Trading"]={emphasis={"economy","anomalies"},stages={"Cost","Reward","Failure"},z=3},
    ["Tower Defense"]={emphasis={"economy","cooldowns","stateMachines"},stages={"Cost","Duration","Result"},z=4},
}
IN.DEFAULT_PROFILE={emphasis={"economy","stateMachines","cooldowns"},stages={"Action","Result","StateAfter"},z=4}
function IN.plan(genre,ctx)
    ctx=ctx or {}
    local g=type(genre)=="table" and genre.result or nil
    local prof=g and IN.PROFILES[g]
    local plan={genre=g or "Unknown",calibrated=false,
        basis=prof and "profile_theo_the_loai_goi_y" or "ho_so_can_bang_mac_dinh",
        emphasis=(prof or IN.DEFAULT_PROFILE).emphasis,priorityStages=(prof or IN.DEFAULT_PROFILE).stages,anomalyZ=(prof or IN.DEFAULT_PROFILE).z,
        methods={},note="The loai chi la goi y chua hieu chuan: ho so chi doi nguong/thu tu uu tien, khong tat chuc nang."}
    local function m(name,on,reason) plan.methods[name]={enabled=on and true or false,reason=reason} end
    m("logic",ctx.hasSpec,ctx.hasSpec and "co dac ta duoc cap quyen" or "khong co dac ta (RUM_Spec_<PlaceId>.json): bo qua phan tich quy tac")
    m("formulas",(ctx.validCalls or 0)>=5,(ctx.validCalls or 0)>=5 and "du goi hop le" or "can >=5 goi hop le")
    m("cooldowns",(ctx.validCalls or 0)>=6,(ctx.validCalls or 0)>=6 and "du goi hop le" or "can >=6 goi hop le")
    m("anomalies",(ctx.validCalls or 0)>=4 or (ctx.stateChanges or 0)>=8,"can playtest co state")
    m("crossSystem",(ctx.mechanisms or 0)>=2,(ctx.mechanisms or 0)>=2 and "co >=2 co che" or "chi co <2 co che")
    return plan
end

-- ---------- 2) Anomaly detection ----------
function IN.anomalies(calls,ST,plan)
    local z=plan and plan.anomalyZ or 4
    local out={}
    local function add(a) a.status="HYPOTHESIS";if #out<40 then out[#out+1]=a end end
    -- (a) so am / NaN / vo han sau khi goi
    local groups={}
    for _,c in ipairs(calls or {}) do
        if valid(c) and type(c.stateDiff)=="table" then
            for k,d in pairs(c.stateDiff) do
                if type(d)=="table" and type(d.before)=="number" and type(d.after)=="number" then
                    if d.after~=d.after or d.after==math.huge or d.after==-math.huge then
                        add({type="non_finite_value",severity="high",remote=tostring(c.remote),key=k,detail="Giá trị sau khi gọi không hữu hạn.",clock=c.clock})
                    elseif d.after<0 and d.before>=0 then
                        add({type="negative_balance",severity="high",remote=tostring(c.remote),key=k,detail=("%s đi từ %s xuống %s sau khi gọi."):format(k,tostring(d.before),tostring(d.after)),clock=c.clock})
                    end
                    local g=tostring(c.remote).."|"..k
                    local gr=groups[g]
                    if not gr then gr={remote=tostring(c.remote),key=k,deltas={},clocks={}};groups[g]=gr end
                    gr.deltas[#gr.deltas+1]=d.after-d.before;gr.clocks[#gr.clocks+1]=c.clock
                end
            end
        end
    end
    -- (b) ngoai le theo do lech tuyet doi trung vi (MAD); phan nhom hang so rieng
    for _,gr in pairs(groups) do
        local n=#gr.deltas
        if n>=6 then
            local med=median(gr.deltas)
            local dev={}
            for i,v in ipairs(gr.deltas) do dev[i]=math.abs(v-med) end
            local mad=median(dev)
            for i,v in ipairs(gr.deltas) do
                local off=math.abs(v-med)
                if mad>0 then
                    local score=off/(1.4826*mad)
                    if score>=z then add({type="delta_outlier",severity="medium",remote=gr.remote,key=gr.key,detail=("Δ=%s lệch khỏi trung vị %s (z=%s, n=%d)."):format(tostring(r2(v)),tostring(r2(med)),tostring(r2(score)),n),clock=gr.clocks[i],z=r2(score)}) end
                elseif off>1e-9 and n>=8 then
                    add({type="breaks_constant",severity="medium",remote=gr.remote,key=gr.key,detail=("%d/%d lần Δ=%s, riêng lần này Δ=%s."):format(n-1,n,tostring(r2(med)),tostring(r2(v))),clock=gr.clocks[i]})
                end
            end
        end
    end
    -- (c) nhay vot / dao dong tren log state
    local byKey={}
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e.to)=="number" and not e.noisy then
            local l=byKey[e.k]
            if not l then l={};byKey[e.k]=l end
            l[#l+1]={c=e.c,v=e.to,from=type(e.from)=="number" and e.from or nil}
        end
    end
    for k,l in pairs(byKey) do
        if #l>=8 then
            local abs={}
            for i,e in ipairs(l) do if e.from then abs[#abs+1]=math.abs(e.v-e.from) end end
            if #abs>=8 then
                local med=median(abs)
                if med>0 then
                    for i,e in ipairs(l) do
                        if e.from and math.abs(e.v-e.from)>=med*20 then add({type="state_jump",severity="medium",key=k,detail=("%s nhảy %s→%s, lớn gấp ≥20 lần bước thường (%s)."):format(k,tostring(e.from),tostring(e.v),tostring(r2(med))),clock=e.c}) break end
                    end
                end
            end
            local flips=0
            for i=3,#l do if l[i].v==l[i-2].v and l[i].v~=l[i-1].v then flips=flips+1 end end
            if flips>=6 and flips>=#l*0.6 then add({type="oscillation",severity="low",key=k,detail=("%s dao động qua lại %d lần (A↔B)."):format(k,flips)}) end
        end
    end
    -- (d) remote goi nhieu lan nhung khong lan nao doi state
    local perRemote={}
    for _,c in ipairs(calls or {}) do
        if valid(c) then
            local pr=perRemote[tostring(c.remote)]
            if not pr then pr={n=0,changed=0};perRemote[tostring(c.remote)]=pr end
            pr.n=pr.n+1
            if next(c.stateDiff or {}) then pr.changed=pr.changed+1 end
        end
    end
    for remote,pr in pairs(perRemote) do
        if pr.n>=5 and pr.changed==0 then add({type="no_effect_remote",severity="low",remote=remote,detail=("%d lần gọi hợp lệ, không lần nào đổi state client."):format(pr.n)}) end
    end
    table.sort(out,function(a,b)
        local rank={high=1,medium=2,low=3}
        if rank[a.severity]~=rank[b.severity] then return rank[a.severity]<rank[b.severity] end
        if a.type~=b.type then return a.type<b.type end
        return tostring(a.remote or a.key)<tostring(b.remote or b.key)
    end)
    return out
end

-- ---------- 3) Logic Intelligence (tu dac ta duoc cap quyen) ----------
local function argShape(s) return (tostring(s or ""):gsub("%-?%d+%.?%d*","#"):sub(1,60)) end
function IN.logic(results,spec,inventoryNames,ST)
    local out={status="no_spec",counts={},chains={},conflicts={},unreachable={},exceptions={},coverage={}}
    if type(spec)~="table" or type(results)~="table" or #results==0 then return out end
    out.status="analyzed"
    local byId={}
    for _,r in ipairs(results) do byId[tostring(r.id)]=r;out.counts[r.verdict]=(out.counts[r.verdict] or 0)+1 end
    -- chuoi phu thuoc: do sau + rule goc chan nhieu rule nhat
    local blocks={}
    local function depth(id,seen)
        seen=seen or {}
        if seen[id] then return 0 end
        seen[id]=true
        local r=byId[id]
        local req=r and r.rule and r.rule.requires
        if type(req)~="table" or #req==0 then return 1 end
        local d=0
        for _,x in ipairs(req) do d=math.max(d,depth(tostring(x),seen)) end
        return d+1
    end
    for _,r in ipairs(results) do
        local req=r.rule and r.rule.requires
        if type(req)=="table" then
            for _,x in ipairs(req) do
                local dep=byId[tostring(x)]
                if dep and dep.verdict~="PASS" then
                    local b=blocks[tostring(x)] or {rule=tostring(x),verdict=dep.verdict,blocks={}}
                    blocks[tostring(x)]=b
                    b.blocks[#b.blocks+1]=r.id
                end
                if dep and dep.verdict=="FAIL" and r.verdict~="FAIL" then
                    out.unreachable[#out.unreachable+1]={rule=r.id,reason="requires "..tostring(x).." đang FAIL: điều kiện tiên quyết không thể thỏa."}
                end
            end
        end
        if type(r.blockedBy)=="table" then
            for _,b in ipairs(r.blockedBy) do
                if tostring(b):find("^state_not_reached:") then out.unreachable[#out.unreachable+1]={rule=r.id,reason="trạng thái tiên quyết chưa từng đạt ("..tostring(b)..")."} end
            end
        end
        local d=depth(tostring(r.id))
        if d>=3 then out.chains[#out.chains+1]={rule=r.id,depth=d} end
    end
    local bl={}
    for _,b in pairs(blocks) do bl[#bl+1]=b end
    table.sort(bl,function(a,b) if #a.blocks~=#b.blocks then return #a.blocks>#b.blocks end return a.rule<b.rule end)
    out.rootBlockers=cap(bl,5)
    table.sort(out.chains,function(a,b) if a.depth~=b.depth then return a.depth>b.depth end return a.rule<b.rule end)
    out.chains=cap(out.chains,5);out.unreachable=cap(out.unreachable,8)
    -- xung dot ky vong: cung remote + khoa, delta khac nhau, khong phan biet duoc bang dieu kien
    local exp={}
    for _,r in ipairs(results) do
        local rule=r.rule
        if type(rule)=="table" and rule.type~="invariant" and type(rule.remote)=="string" and type(rule.expect)=="table" and type(rule.expect.changes)=="table" then
            for _,c in ipairs(rule.expect.changes) do
                if type(c)=="table" and type(c.key)=="string" and type(c.delta)=="number" then
                    local k=rule.remote.."|"..c.key
                    exp[k]=exp[k] or {}
                    local plain=(not rule.requires) and (not rule.requiresState)
                    exp[k][#exp[k]+1]={id=tostring(r.id),delta=c.delta,plain=plain}
                end
            end
        end
    end
    for k,l in pairs(exp) do
        for i=1,#l do for j=i+1,#l do
            if l[i].delta~=l[j].delta and l[i].plain and l[j].plain then
                out.conflicts[#out.conflicts+1]={rules={l[i].id,l[j].id},on=k,detail=("Hai rule kỳ vọng Δ khác nhau (%s vs %s) mà không có điều kiện phân biệt."):format(tostring(l[i].delta),tostring(l[j].delta))}
            end
        end end
    end
    -- invariant min/max khong the giu neu rule remote tru vuot gioi han (kiem tra tinh)
    for _,r in ipairs(results) do
        local rule=r.rule
        if type(rule)=="table" and rule.type=="invariant" and type(rule.key)=="string" and rule.min~=nil then
            for _,r2x in ipairs(results) do
                local x=r2x.rule
                if type(x)=="table" and type(x.expect)=="table" and type(x.expect.changes)=="table" then
                    for _,c in ipairs(x.expect.changes) do
                        if type(c)=="table" and c.key==rule.key and type(c.delta)=="number" and c.delta<0 and r2x.verdict=="PASS" and r.verdict=="FAIL" then
                            out.conflicts[#out.conflicts+1]={rules={tostring(r.id),tostring(r2x.id)},on=rule.key,detail="Rule trừ khóa vẫn PASS nhưng invariant giới hạn dưới của khóa đó FAIL: thiếu kiểm tra đủ số dư (nghi lỗ hổng điều kiện)."}
                        end
                    end
                end
            end
        end
    end
    out.conflicts=cap(out.conflicts,8)
    -- ngoai le: cac lan FAIL tap trung o 1 dang tham so trong khi co lan PASS
    for _,r in ipairs(results) do
        if r.verdict=="FAIL" and type(r.failures)=="table" and (r.passed or 0)>0 then
            local shapes,n={}, 0
            for _,f in ipairs(r.failures) do local s=argShape(f.args);shapes[s]=(shapes[s] or 0)+1;n=n+1 end
            local best,bn
            for s,c in pairs(shapes) do if not bn or c>bn then best,bn=s,c end end
            local declared=false
            if type(r.rule)=="table" and type(r.rule.exceptions)=="table" then
                for _,ex in ipairs(r.rule.exceptions) do
                    for _,f in ipairs(r.failures) do if type(ex)=="string" and tostring(f.args):find(ex,1,true) then declared=true end end
                end
            end
            if n>=2 and bn==n then
                out.exceptions[#out.exceptions+1]={rule=tostring(r.id),argShape=best,failures=n,passes=r.passed,declared=declared,status="HYPOTHESIS",
                    detail=declared and "Lỗi khớp ngoại lệ đã khai báo trong đặc tả." or "Mọi lần FAIL cùng một dạng tham số trong khi có lần PASS: ứng viên ngoại lệ chưa khai báo."}
            end
        end
    end
    out.exceptions=cap(out.exceptions,8)
    -- do phu dac ta
    local specSys,missRemote,missKey,declared=0,{}, {},{}
    for _,s in ipairs(type(spec.systems)=="table" and spec.systems or {}) do
        specSys=specSys+1
        for _,rn in ipairs(type(s.remotes)=="table" and s.remotes or {}) do
            declared[tostring(rn)]=true
            if inventoryNames and not inventoryNames[tostring(rn)] and #missRemote<10 then missRemote[#missRemote+1]=tostring(s.id)..":"..tostring(rn) end
        end
        for _,k in ipairs(type(s.keys)=="table" and s.keys or {}) do
            if not (ST and ST.keys and ST.keys[k]) and #missKey<10 then missKey[#missKey+1]=tostring(s.id)..":"..tostring(k) end
        end
    end
    local undeclared={}
    for name in pairs(inventoryNames or {}) do if not declared[name] and #undeclared<15 then undeclared[#undeclared+1]=name end end
    table.sort(undeclared)
    out.coverage={specSystems=specSys,remotesNotInGame=missRemote,keysNotCaptured=missKey,undeclaredRemotes=undeclared}
    return out
end

-- ---------- 4) Cross-System: anh huong giua co che ----------
-- A anh huong B neu A ghi (tuong quan khong phai nen) vao khoa K ma B (a) lien ket, (b) dung lam dieu kien an, hoac (c) dung lam dau vao cong thuc
function IN.cross(mechs)
    local writers,readers={}, {}
    local function add(t,k,m,why) t[k]=t[k] or {};t[k][#t[k]+1]={m=m,why=why} end
    for _,m in ipairs(mechs) do
        for _,c in ipairs(m.correlations or {}) do if not c.ambient and (c.hits or 0)>=2 then add(writers,tostring(c.key),m,"ghi") end end
        for _,k in ipairs(m.stateKeys or {}) do add(readers,tostring(k),m,"lien_ket") end
        for _,c in ipairs(m.contradictions or {}) do
            local hc=c.hiddenCondition and c.hiddenCondition.candidates and c.hiddenCondition.candidates[1]
            if hc and hc.preKey then add(readers,tostring(hc.preKey),m,"dieu_kien_an") end
        end
        for _,f in ipairs(m.logic and m.logic.formulas or {}) do
            local from=type(f.from)=="string" and f.from:match("^state:(.+)$")
            if from then add(readers,from,m,"dau_vao_cong_thuc") end
        end
    end
    local edges,seen={}, {}
    for k,ws in pairs(writers) do
        for _,w in ipairs(ws) do
            for _,rd in ipairs(readers[k] or {}) do
                if rd.m~=w.m then
                    local id=tostring(w.m.system).."\1"..tostring(rd.m.system).."\1"..k
                    if not seen[id] then
                        seen[id]=true
                        edges[#edges+1]={from=w.m.system,to=rd.m.system,via=k,kind=rd.why,
                            strength=(rd.why=="dieu_kien_an" or rd.why=="dau_vao_cong_thuc") and "strong" or "weak",status="HYPOTHESIS"}
                    end
                end
            end
        end
    end
    table.sort(edges,function(a,b)
        if a.strength~=b.strength then return a.strength=="strong" end
        if a.from~=b.from then return tostring(a.from)<tostring(b.from) end
        if a.to~=b.to then return tostring(a.to)<tostring(b.to) end
        return a.via<b.via
    end)
    local deg={}
    for _,e in ipairs(edges) do
        deg[tostring(e.from)]=(deg[tostring(e.from)] or 0)+1
        deg[tostring(e.to)]=(deg[tostring(e.to)] or 0)+1
    end
    local hubs={}
    for n,d in pairs(deg) do if d>=3 then hubs[#hubs+1]={system=n,links=d} end end
    table.sort(hubs,function(a,b) if a.links~=b.links then return a.links>b.links end return a.system<b.system end)
    -- vong 2 chieu: A<->B cung qua cac khoa => phu thuoc vong
    local pair,cycles={}, {}
    for _,e in ipairs(edges) do pair[tostring(e.from).."\1"..tostring(e.to)]=e end
    for _,e in ipairs(edges) do
        local back=pair[tostring(e.to).."\1"..tostring(e.from)]
        if back and tostring(e.from)<tostring(e.to) then cycles[#cycles+1]={a=e.from,b=e.to,via={e.via,back.via}} end
    end
    -- rui ro lan truyen: B phu thuoc A nhung A chua duoc kiem chung (khong SUPPORTED)
    local risks={}
    local verdictOf={}
    for _,m in ipairs(mechs) do verdictOf[tostring(m.system)]=m.verdict end
    for _,e in ipairs(edges) do
        if e.strength=="strong" and verdictOf[tostring(e.from)]~="SUPPORTED" and verdictOf[tostring(e.to)]=="SUPPORTED" then
            risks[#risks+1]={system=e.to,dependsOn=e.from,via=e.via,detail="Kết luận của "..tostring(e.to).." dựa vào khóa do "..tostring(e.from).." ghi, nhưng "..tostring(e.from).." chưa SUPPORTED."}
        end
    end
    return {edges=cap(edges,30),hubs=cap(hubs,5),cycles=cap(cycles,5),propagationRisks=cap(risks,8),edgeCount=#edges}
end

-- ---------- 5) Evidence Intelligence: nhieu nguon doc lap ----------
-- ctx: {spec=doc, invPath/invName, ST, ledgerSessions}
function IN.evidence(m,ctx)
    local src,dis={}, {}
    local function s(name,ok,note) src[#src+1]={source=name,agrees=ok and true or false,note=note} end
    local v=m.verification or {}
    if (v.ok or 0)>0 then s("inventory",true,"remote/khóa tồn tại trong kiểm kê") elseif (v.refs or 0)>0 then s("inventory",false,"tham chiếu không khớp kiểm kê") end
    local real=0
    for _,c in ipairs(m.correlations or {}) do if not c.ambient and (c.calls or 0)>=3 then real=real+1 end end
    if real>0 then s("playtest_correlation",true,real.." tương quan Remote→state (không phải nền)") end
    local capt=0
    for _,k in ipairs(m.stateKeys or {}) do if ctx.ST and ctx.ST.keys and ctx.ST.keys[k] then capt=capt+1 end end
    if capt>0 then s("state_capture",true,capt.." khóa state bắt được") end
    if (m.evidence and m.evidence.observedRemotes or 0)>0 then s("observed_calls",true,"có lần gọi remote được quan sát") end
    if (m.evidence and m.evidence.scripts or 0)>0 then s("script_static",true,"script tham chiếu") end
    local pass,fail=0,0
    for _,r in ipairs(m.rules or {}) do if r.verdict=="PASS" then pass=pass+1 elseif r.verdict=="FAIL" then fail=fail+1 end end
    if pass>0 then s("spec_rules",true,pass.." rule PASS") end
    if fail>0 then s("spec_rules",false,fail.." rule FAIL") end
    if (m.history and m.history.sessions or 0)>=2 then s("cross_session",true,m.history.sessions.." phiên cùng phiên bản game") end
    -- bat dong giua cac nguon
    if real>0 and fail>0 then dis[#dis+1]="Playtest thấy tác động nhưng rule đặc tả FAIL: đặc tả hoặc diễn giải sai." end
    if pass>0 and #(m.contradictions or {})>0 then dis[#dis+1]="Rule PASS nhưng Remote→state không nhất quán." end
    if (m.evidence and m.evidence.scripts or 0)>0 and (m.stages and m.stages.Action~="Observed") then dis[#dis+1]="Script có tham chiếu nhưng hành động chưa từng được quan sát." end
    if ctx.spec and type(ctx.spec.systems)=="table" then
        local declared=false
        for _,sy in ipairs(ctx.spec.systems) do
            if tostring(sy.id):lower()==tostring(m.system):lower() then
                declared=true
                local match=false
                for _,rn in ipairs(type(sy.remotes)=="table" and sy.remotes or {}) do
                    for _,p in ipairs(m.remotes or {}) do if lastSeg(p)==tostring(rn) then match=true end end
                end
                s("spec_declaration",match,match and "đặc tả khai báo remote trùng" or "đặc tả khai báo remote khác với remote đã gắn")
                if not match and #m.remotes>0 then dis[#dis+1]="Đặc tả khai báo remote khác với remote RUM gắn cho cơ chế này." end
            end
        end
        if not declared then s("spec_declaration",false,nil) src[#src]=nil end
    end
    local agree=0
    local kinds={}
    for _,x in ipairs(src) do if x.agrees and not kinds[x.source] then kinds[x.source]=true;agree=agree+1 end end
    local level=(agree>=3 and #dis==0) and "MULTI" or (agree>=2 and "DUAL") or (agree==1 and "SINGLE") or "NONE"
    return {level=level,independentSources=agree,sources=src,disagreements=dis}
end

-- ---------- 7) Hoi quy V8M: ket qua tung lan quet (V8M) so voi Master (MDB.analyze) ----------
-- Muc dich: co bang chung thuc te rang Master khong mat gi so voi V8M tung lan quet truoc khi can nhac bo phan trung lap.
local FRANK={Observed=4,Partial=3,Inferred=2,Unavailable=1,Missing=0}
function IN.compareMechanisms(perScan,master)
    local res={perScanItems=0,masterItems=0,lost={},regressedFields={},improvedFields=0,regressedCount=0}
    if type(perScan)~="table" or type(master)~="table" then res.verdict="NO_DATA";return res end
    local by={}
    for _,m in ipairs(master) do by[tostring(m.system)]=m;res.masterItems=res.masterItems+1 end
    for _,p in ipairs(perScan) do
        res.perScanItems=res.perScanItems+1
        local m=by[tostring(p.system)]
        if not m then
            if #res.lost<10 then res.lost[#res.lost+1]=tostring(p.system) end
            res.lostCount=(res.lostCount or 0)+1
        else
            for name,pf in pairs(p.fields or {}) do
                local mf=m.fields and m.fields[name]
                local a,b=FRANK[pf.status] or 0,FRANK[mf and mf.status] or 0
                if a>b then
                    res.regressedCount=res.regressedCount+1
                    if #res.regressedFields<10 then res.regressedFields[#res.regressedFields+1]={system=tostring(p.system),field=name,perScan=pf.status,master=mf and mf.status or "absent"} end
                elseif b>a then res.improvedFields=res.improvedFields+1 end
            end
        end
    end
    res.lostCount=res.lostCount or 0
    table.sort(res.lost)
    table.sort(res.regressedFields,function(x,y) if x.system~=y.system then return x.system<y.system end return x.field<y.field end)
    if res.perScanItems==0 then res.verdict="NO_DATA"
    elseif res.lostCount==0 and res.regressedCount==0 then res.verdict="NO_LOSS_OBSERVED" else res.verdict="LOSS_OBSERVED" end
    return res
end
-- tich luy qua cac phien (idempotent theo sessionId): khi nao du bang chung de can nhac bo V8M tung lan quet
function IN.v8mEvidence(ledger,sid,cmp)
    local L=ledger
    if not L then return nil end
    L.v8m=L.v8m or {compared=0,noLoss=0,lossRuns=0}
    if sid and L.v8m.last~=sid and cmp and cmp.verdict~="NO_DATA" then
        L.v8m.last=sid
        L.v8m.compared=L.v8m.compared+1
        if cmp.verdict=="NO_LOSS_OBSERVED" then L.v8m.noLoss=L.v8m.noLoss+1 else L.v8m.lossRuns=L.v8m.lossRuns+1 end
    end
    local v=L.v8m
    local enough=v.compared>=5 and v.lossRuns==0
    return {compared=v.compared,noLoss=v.noLoss,lossRuns=v.lossRuns,
        advice=enough and "Đủ bằng chứng ban đầu (≥5 phiên, chưa lần nào mất) để CÂN NHẮC bỏ V8M từng lần quét; cần xác nhận trên game thật trước khi bỏ." or
            (v.lossRuns>0 and "Có phiên Master thiếu so với V8M từng lần quét: GIỮ V8M từng lần quét." or "Chưa đủ bằng chứng (cần ≥5 phiên so sánh): GIỮ V8M từng lần quét.")}
end

-- ---------- 6) Root cause: xep hang nguyen nhan co the ----------
function IN.rootCause(m,anomalies)
    local out={}
    local function cause(problem,list)
        table.sort(list,function(a,b) if a.weight~=b.weight then return a.weight>b.weight end return a.cause<b.cause end)
        local c={}
        for i,x in ipairs(list) do if i<=3 then c[i]={cause=x.cause,likelihood=x.weight>=3 and "high" or (x.weight==2 and "medium" or "low"),evidence=x.evidence,verifyBy=x.verify} end end
        if #c>0 then out[#out+1]={problem=problem,candidates=c,status="HYPOTHESIS"} end
    end
    for _,c in ipairs(m.contradictions or {}) do
        local l={}
        local hc=c.hiddenCondition and c.hiddenCondition.candidates and c.hiddenCondition.candidates[1]
        if hc then l[#l+1]={cause="Điều kiện ẩn trên "..tostring(hc.preKey),weight=3,evidence=hc.rule.." (hit "..tostring(hc.hit[1])..".."..tostring(hc.hit[2])..", miss "..tostring(hc.miss[1])..".."..tostring(hc.miss[2])..")",verify="Thử hành động ở mức "..tostring(hc.preKey).." sát ngưỡng"} end
        if c.timeCondition then l[#l+1]={cause="Thời gian hồi",weight=3,evidence=("thành công cần ≥%ss kể từ lần trước"):format(tostring(c.timeCondition.afterSeconds)),verify="Gọi cách nhau đúng ngưỡng"} end
        l[#l+1]={cause="Thiếu mẫu / lần gọi chồng nhau",weight=1,evidence=("%d lần gọi, %d có đổi"):format(c.calls or 0,c.hits or 0),verify="Lặp hành động tách quãng ≥1s"}
        cause(("Mâu thuẫn %s→%s"):format(lastSeg(c.remote),tostring(c.key)),l)
    end
    for _,r in ipairs(m.rules or {}) do
        if r.verdict=="FAIL" then
            local l={}
            for _,f in ipairs(m.logic and m.logic.formulas or {}) do
                l[#l+1]={cause="Công thức quan sát khác kỳ vọng của rule",weight=2,evidence=("%s→%s: %s"):format(lastSeg(f.remote),tostring(f.key),f.kind=="constant" and ("Δ="..tostring(f.value)) or ("Δ=%s×%s"):format(tostring(f.slope),tostring(f.from))),verify="So Δ rule với công thức"}
            end
            if #(m.contradictions or {})>0 then l[#l+1]={cause="Hành động có điều kiện ẩn nên rule tuyệt đối sai",weight=3,evidence=#m.contradictions.." mâu thuẫn cùng cơ chế",verify="Khai báo điều kiện/ngoại lệ trong rule"} end
            l[#l+1]={cause="Rule/đặc tả viết sai hoặc lỗi thời",weight=1,evidence="rule "..tostring(r.id).." FAIL",verify="Đối chiếu đặc tả với bản game hiện tại"}
            cause("Rule "..tostring(r.id).." FAIL",l)
        end
    end
    for _,a in ipairs(anomalies or {}) do
        local l={}
        if a.type=="negative_balance" then
            l[#l+1]={cause="Thiếu kiểm tra đủ số dư ở server hoặc giá trị hiển thị chưa đồng bộ",weight=2,evidence=a.detail,verify="Gọi khi số dư thấp và ghi lại phản hồi"}
            l[#l+1]={cause="Hai lần gọi chồng nhau cùng trừ",weight=2,evidence="kiểm tra concurrentCalls",verify="Gọi tách quãng"}
        elseif a.type=="delta_outlier" or a.type=="breaks_constant" then
            l[#l+1]={cause="Điều kiện thưởng/phạt ngẫu nhiên hoặc sự kiện",weight=2,evidence=a.detail,verify="Lặp thêm ≥10 lần để xem tỷ lệ"}
            l[#l+1]={cause="Nhiễu từ nguồn khác đổi cùng khóa",weight=1,evidence="khóa có thể bị nguồn khác tác động",verify="Tắt hoạt động khác khi REC"}
        elseif a.type=="state_jump" then
            l[#l+1]={cause="Sự kiện lớn (mở khóa, nhận thưởng, dịch chuyển)",weight=2,evidence=a.detail,verify="Ghi lại thao tác ngay trước lúc nhảy"}
        elseif a.type=="no_effect_remote" then
            l[#l+1]={cause="Remote chỉ tác động phía server không phản ánh lên state client",weight=2,evidence=a.detail,verify="Quan sát UI/phản hồi nhận về"}
            l[#l+1]={cause="Thiếu khóa state cần theo dõi",weight=1,evidence="chưa bắt được khóa liên quan",verify="Mở rộng khóa theo dõi"}
        elseif a.type=="oscillation" then
            l[#l+1]={cause="Vòng lặp hiển thị/animation hoặc hai hệ thống tranh chấp một khóa",weight=2,evidence=a.detail,verify="Kiểm tra hai nguồn ghi cùng khóa"}
        end
        if #l>0 then cause("Bất thường "..a.type..(a.key and (" ("..tostring(a.key)..")") or ""),l) end
    end
    return cap(out,6)
end

-- ---------- kiem thu hoi quy voi du lieu co dinh ----------
RUM.Tests.add("intel.thich nghi: ho so theo the loai; khong dac ta thi bo qua logic",function()
    local p=IN.plan({result="Tycoon"},{hasSpec=false,validCalls=10,mechanisms=3})
    if p.priorityStages[1]~="Cost" or p.methods.logic.enabled or not p.methods.formulas.enabled then return false,"tycoon" end
    local u=IN.plan({result="Unknown"},{hasSpec=true,validCalls=2,mechanisms=1})
    return (u.basis=="ho_so_can_bang_mac_dinh" and u.methods.logic.enabled and not u.methods.formulas.enabled and not u.methods.crossSystem.enabled) or false,"mac dinh"
end)
RUM.Tests.add("intel.bat thuong: so am, ngoai le MAD, khong tac dung; du lieu on dinh khong bao gia",function()
    local calls={}
    for i=1,8 do calls[#calls+1]={remote="G.Buy",observed=true,clock=i,stateDiff={Coins={before=100,after=90}}} end
    for i=1,5 do calls[#calls+1]={remote="G.Ping",observed=true,clock=20+i,stateDiff={}} end
    if #IN.anomalies(calls,{log={}},{anomalyZ=4})~=1 then return false,"du lieu on dinh chi duoc bao no_effect_remote" end
    local c2={}
    local d={-10,-12,-11,-9,-10,-11,-10,-90}
    for i,v in ipairs(d) do c2[#c2+1]={remote="G.Buy",observed=true,clock=i,stateDiff={Coins={before=100,after=100+v}}} end
    c2[#c2+1]={remote="G.Pay",observed=true,clock=50,stateDiff={Gems={before=5,after=-3}}}
    local a=IN.anomalies(c2,{log={}},{anomalyZ=4})
    local neg,out
    for _,x in ipairs(a) do if x.type=="negative_balance" then neg=x elseif x.type=="delta_outlier" then out=x end end
    return (neg and neg.key=="Gems" and out and out.remote=="G.Buy") or false,"so am/ngoai le"
end)
RUM.Tests.add("intel.logic: chuoi phu thuoc, rule goc, xung dot, khong the dat, ngoai le chua khai bao",function()
    local R=function(id,verdict,rule,extra) local r={id=id,verdict=verdict,rule=rule} for k,v in pairs(extra or {}) do r[k]=v end return r end
    local results={
        R("a","FAIL",{type="remote",remote="Buy",expect={changes={{key="Coins",delta=-10}}}},{passed=3,failures={{args="\"x\", 5"},{args="\"x\", 7"}}}),
        R("b","NO DATA",{type="remote",remote="Sell",requires={"a"},expect={changes={{key="Coins",delta=5}}}}),
        R("c","NO DATA",{type="remote",remote="Sell2",requires={"b"}}),
        R("d","PASS",{type="remote",remote="Buy",expect={changes={{key="Coins",delta=-12}}}}),
    }
    local spec={systems={{id="Shop",remotes={"Buy","Ghost"},keys={"Coins","Gone"}}}}
    local L=IN.logic(results,spec,{Buy=true,Other=true},{keys={Coins={}}})
    if L.status~="analyzed" or #L.rootBlockers<1 or L.rootBlockers[1].rule~="a" then return false,"rule goc" end
    if #L.unreachable<1 then return false,"khong the dat" end
    if #L.conflicts<1 then return false,"xung dot" end
    if #L.exceptions<1 or L.exceptions[1].declared then return false,"ngoai le" end
    if L.chains[1] and L.chains[1].depth<3 then return false,"chuoi" end
    local cv=L.coverage
    return (cv.remotesNotInGame[1]=="Shop:Ghost" and cv.keysNotCaptured[1]=="Shop:Gone" and cv.undeclaredRemotes[1]=="Other") or false,"do phu"
end)
RUM.Tests.add("intel.logic: khong co dac ta -> no_spec",function()
    return IN.logic({}, nil,{}, {}).status=="no_spec"
end)
RUM.Tests.add("intel.cross: A ghi khoa -> B dung lam dieu kien an; rui ro lan truyen",function()
    local A={system="Mine",verdict="PARTIAL",correlations={{key="Ore",hits=5,calls=5}},stateKeys={"Ore"},contradictions={},logic={formulas={}}}
    local B={system="Shop",verdict="SUPPORTED",correlations={},stateKeys={},contradictions={{hiddenCondition={candidates={{preKey="Ore",rule="Ore>=5"}}}}},logic={formulas={}}}
    local c=IN.cross({A,B})
    local e=c.edges[1]
    return (e and e.from=="Mine" and e.to=="Shop" and e.via=="Ore" and e.strength=="strong" and #c.propagationRisks==1) or false,"canh/rui ro"
end)
RUM.Tests.add("intel.bang chung: nhieu nguon doc lap; bat dong ha muc",function()
    local m={system="Shop",remotes={"G.Buy"},stateKeys={"Coins"},stages={Action="Observed"},verification={ok=2,refs=2},
        correlations={{calls=5,hits=5}},evidence={observedRemotes=3,scripts=0},rules={},contradictions={},history={sessions=1}}
    local e=IN.evidence(m,{ST={keys={Coins={}}}})
    if e.level~="MULTI" or e.independentSources<3 then return false,"multi "..e.level end
    m.rules={{verdict="FAIL"}}
    local e2=IN.evidence(m,{ST={keys={Coins={}}}})
    return (e2.level~="MULTI" and #e2.disagreements>=1) or false,"bat dong"
end)
RUM.Tests.add("intel.nguyen nhan goc: dieu kien an xep truoc thieu mau; anomaly co nguyen nhan",function()
    local m={contradictions={{remote="G.Buy",key="Coins",calls=6,hits=3,hiddenCondition={candidates={{preKey="Level",rule="Level>=3",hit={3,9},miss={1,2}}}}}},rules={},logic={formulas={}}}
    local rc=IN.rootCause(m,{{type="negative_balance",key="Gems",detail="x"}})
    if #rc<2 then return false,"thieu nhom" end
    local c1=rc[1].candidates
    return (c1[1].cause:find("Level",1,true) and c1[1].likelihood=="high" and c1[#c1].likelihood=="low") or false,"xep hang"
end)

RUM.Tests.add("intel.hoi quy V8M: Master khong mat -> NO_LOSS; mat co che/truong -> LOSS; tich luy bang chung",function()
    local function it(sys,st) return {system=sys,fields={Action={status=st},Result={status="Observed"}}} end
    local ok=IN.compareMechanisms({it("A","Observed"),it("B","Partial")},{it("A","Observed"),it("B","Observed"),it("C","Observed")})
    if ok.verdict~="NO_LOSS_OBSERVED" or ok.improvedFields~=1 then return false,"no loss: "..tostring(ok.verdict) end
    local bad=IN.compareMechanisms({it("A","Observed"),it("D","Partial")},{it("A","Missing")})
    if bad.verdict~="LOSS_OBSERVED" or bad.lost[1]~="D" or bad.regressedFields[1].field~="Action" then return false,"loss" end
    local L={}
    for i=1,5 do IN.v8mEvidence(L,"S"..i,ok) end
    IN.v8mEvidence(L,"S5",ok)   -- cung phien: khong cong don
    local e=IN.v8mEvidence(L,"S5",ok)
    if e.compared~=5 or not e.advice:find("CÂN NHẮC",1,true) then return false,"tich luy" end
    IN.v8mEvidence(L,"S6",bad)
    return IN.v8mEvidence(L,"S6",bad).advice:find("GIỮ",1,true)~=nil,"mat thi giu"
end)

-- ---------- 8) Runtime / Integrity / Property / Change (V10.5): chi doc du lieu da co, khong quet lai ----------
local function pct(t,p)
    local s={} for i,v in ipairs(t) do s[i]=v end
    table.sort(s)
    if #s==0 then return nil end
    return s[math.max(1,math.min(#s,math.ceil(p*#s)))]
end
local function vtype(v)
    if type(v)=="table" then return "table" end
    return type(v)
end
-- Runtime: do tre phan hoi, do on dinh cua cua so quan sat, troi trang thai ngoai ke hoach
function IN.runtime(calls,window)
    window=window or 2
    local lat,settleOpen,withSettle,perRemote={}, 0,0,{}
    local wins,winLong,winShort={}, 0,0
    local drift,driftChecks,byRemote={}, 0,{}
    local list={}
    for _,c in ipairs(calls or {}) do if c.observed==true then list[#list+1]=c end end
    table.sort(list,function(a,b) return (tonumber(a.clock) or tonumber(a.t) or 0)<(tonumber(b.clock) or tonumber(b.t) or 0) end)
    for _,c in ipairs(list) do
        local rm=tostring(c.remote)
        if type(c.latency)=="number" then
            lat[#lat+1]=c.latency
            local pr=perRemote[rm]
            if not pr then pr={};perRemote[rm]=pr end
            pr[#pr+1]=c.latency
        end
        if type(c.settle)=="number" then
            withSettle=withSettle+1
            if c.window then
                if c.settleOpen==true then settleOpen=settleOpen+1 end
            elseif c.settle>=window-0.35 then settleOpen=settleOpen+1 end
        end
        if type(c.window)=="number" then
            wins[#wins+1]=c.window
            if c.window>2.2 then winLong=winLong+1 elseif c.window<1.8 then winShort=winShort+1 end
        end
    end
    -- troi: gia tri truoc lan goi sau khac gia tri sau lan goi truoc tren cung khoa (co thay doi khong do lan goi nao)
    for i=2,#list do
        local a,b=list[i-1],list[i]
        if valid(a) and valid(b) and type(a.preState)=="table" and type(b.preState)=="table" then
            for k,pv in pairs(b.preState) do
                local expect
                if type(a.stateDiff)=="table" and type(a.stateDiff[k])=="table" then expect=a.stateDiff[k].after else expect=a.preState[k] end
                if type(expect)=="number" and type(pv)=="number" then
                    driftChecks=driftChecks+1
                    if math.abs(pv-expect)>1e-9 then
                        local rm=tostring(b.remote)
                        byRemote[rm]=(byRemote[rm] or 0)+1
                        if #drift<8 then drift[#drift+1]={key=k,after_prev=expect,before_next=pv,remote=rm,clock=b.clock} end
                    end
                end
            end
        end
    end
    local per={}
    for rm,t in pairs(perRemote) do per[#per+1]={remote=rm,n=#t,median=r2(median(t)),p90=r2(pct(t,0.9))} end
    table.sort(per,function(a,b) if a.median~=b.median then return a.median>b.median end return a.remote<b.remote end)
    local nd=0 for _,v in pairs(byRemote) do nd=nd+v end
    local out={status="OBSERVED_TIMING",samples=#lat,
        latency=#lat>0 and {median=r2(median(lat)),p90=r2(pct(lat,0.9)),max=r2(pct(lat,1))} or nil,
        slowestRemotes=cap(per,5),
        adaptiveWindow=#wins>0 and {median=r2(median(wins)),extended=winLong,shortened=winShort,of=#wins} or nil,
        windowStillChanging=withSettle>0 and {n=settleOpen,of=withSettle,share=r2(settleOpen/withSettle)} or nil,
        unattributedDrift=driftChecks>0 and {checks=driftChecks,mismatches=nd,share=r2(nd/driftChecks),examples=drift} or nil,
        notes={}}
    if out.windowStillChanging and out.windowStillChanging.share>=0.3 then out.notes[#out.notes+1]="Nhiều lần gọi vẫn đang đổi trạng thái khi hết cửa sổ quan sát: hiệu ứng chậm có thể bị bỏ sót (HYPOTHESIS)." end
    if out.unattributedDrift and out.unattributedDrift.share>=0.2 then out.notes[#out.notes+1]="Trạng thái đổi giữa các lần gọi mà không do lần gọi nào: có tiến trình nền/người chơi khác, quy tắc 'một lần gọi = một thay đổi' kém tin cậy (HYPOTHESIS)." end
    if #lat==0 then out.notes[#out.notes+1]="Chưa có dữ liệu độ trễ (phiên quét cũ hoặc chưa quan sát được lần gọi nào)." end
    return out
end

-- Integrity: kiem tra tinh nhat quan giua cac nguon cua chinh du lieu da thu
function IN.integrity(calls,window)
    window=window or 2
    local checked,issues=0,{}
    local function bump(t,ex)
        local x=issues[t]
        if not x then x={type=t,count=0,example=ex};issues[t]=x end
        x.count=x.count+1
    end
    for _,c in ipairs(calls or {}) do
        if c.observed==true then
            checked=checked+1
            if type(c.preState)~="table" then bump("missing_pre_state",tostring(c.remote)) end
            if type(c.stateDiff)=="table" then
                for k,d in pairs(c.stateDiff) do
                    if type(d)=="table" then
                        if d.before==d.after then bump("noop_diff",tostring(c.remote).."."..tostring(k)) end
                        if d.before~=nil and d.after~=nil and vtype(d.before)~=vtype(d.after) and d.before~="<absent>" and d.after~="<absent>" then bump("type_changed_in_diff",tostring(c.remote).."."..tostring(k)) end
                        if type(c.preState)=="table" and type(d.before)=="number" and type(c.preState[k])=="number" and math.abs(c.preState[k]-d.before)>1e-9 then bump("pre_state_mismatch",tostring(c.remote).."."..tostring(k)) end
                    end
                end
            else
                bump("missing_state_diff",tostring(c.remote))
            end
            if c.outcome=="state_changed" and (type(c.stateDiff)~="table" or next(c.stateDiff)==nil) then bump("outcome_without_diff",tostring(c.remote)) end
            if c.outcome=="no_change" and type(c.stateDiff)=="table" and next(c.stateDiff)~=nil then bump("diff_without_outcome",tostring(c.remote)) end
            if type(c.latency)=="number" and (c.latency<0 or c.latency>math.max(window,tonumber(c.window) or 0)+0.5) then bump("latency_out_of_window",tostring(c.remote)) end
            if c.concurrentCalls then bump("confounded_by_concurrent_calls",tostring(c.remote)) end
        end
    end
    local list,bad={}, 0
    for _,x in pairs(issues) do list[#list+1]=x;bad=bad+x.count end
    table.sort(list,function(a,b) if a.count~=b.count then return a.count>b.count end return a.type<b.type end)
    local score=checked>0 and math.max(0,1-bad/(checked*4)) or nil
    return {status="OBSERVED_DATA_CHECK",checked=checked,issueCount=bad,score=score and r2(score) or nil,issues=cap(list,10),
        note="Điểm chỉ phản ánh tính nhất quán nội bộ của dữ liệu đã thu, không phải độ đúng so với server."}
end

-- Property Analysis + Change Tracking tren db.objects (o.rec.properties, o.log, o.changes)
function IN.properties(objects)
    local byClassProp,volatile={}, {}
    local function typeOf(v) if type(v)=="table" then return "table" end return type(v) end
    for key,o in pairs(objects or {}) do
        if type(o)=="table" and type(o.rec)=="table" then
            local cls=o.rec.className or "?"
            if type(o.rec.properties)=="table" then
                for p,v in pairs(o.rec.properties) do
                    local g=cls.."."..p
                    local x=byClassProp[g]
                    if not x then x={class=cls,prop=p,types={},n=0,example={}};byClassProp[g]=x end
                    local t=typeOf(v)
                    x.types[t]=(x.types[t] or 0)+1
                    x.n=x.n+1
                    if not x.example[t] then x.example[t]=key end
                end
            end
            if (o.changes or 0)>0 or (o.disappearances or 0)>0 then
                volatile[#volatile+1]={key=key,changes=o.changes or 0,appearances=o.appearances,disappearances=o.disappearances or 0,class=cls,last=type(o.log)=="table" and o.log[#o.log] or nil}
            end
        end
    end
    local inconsistent={}
    for _,x in pairs(byClassProp) do
        local nt=0 for _ in pairs(x.types) do nt=nt+1 end
        if nt>1 then inconsistent[#inconsistent+1]={class=x.class,property=x.prop,types=x.types,samples=x.n,example=x.example} end
    end
    table.sort(inconsistent,function(a,b) if a.samples~=b.samples then return a.samples>b.samples end return a.class..a.property<b.class..b.property end)
    table.sort(volatile,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
    return {status="OBSERVED_STRUCTURE",propertyGroups=(function() local n=0 for _ in pairs(byClassProp) do n=n+1 end return n end)(),
        typeInconsistent=cap(inconsistent,10),volatileObjects=cap(volatile,10),volatileTotal=#volatile,
        note="Kiểu khác nhau trong cùng lớp+thuộc tính có thể do giá trị NaN/mã hóa (chuỗi) hoặc dữ liệu nhiễm; cần đối chiếu thủ công."}
end

-- tinh chat luong du lieu tong hop (de bao cao thong nhat va Quality Gate dung)
function IN.dataQuality(integrity,runtime,props)
    local parts,notes={}, {}
    if integrity and integrity.score then parts[#parts+1]=integrity.score end
    if runtime and runtime.unattributedDrift then parts[#parts+1]=math.max(0,1-runtime.unattributedDrift.share) end
    if runtime and runtime.windowStillChanging then parts[#parts+1]=math.max(0,1-runtime.windowStillChanging.share) end
    if #parts==0 then return {score=nil,level="UNKNOWN",notes={"Chưa đủ dữ liệu để chấm."}} end
    local s=0 for _,v in ipairs(parts) do s=s+v end
    s=s/#parts
    if props and #props.typeInconsistent>0 then notes[#notes+1]=("%d thuộc tính lệch kiểu giữa các đối tượng."):format(#props.typeInconsistent) end
    return {score=r2(s),level=s>=0.85 and "HIGH" or (s>=0.6 and "MEDIUM" or "LOW"),inputs=#parts,notes=notes}
end

RUM.Tests.add("intel.runtime: do tre, troi trang thai giua cac lan goi, cua so chua on dinh",function()
    local calls={}
    for i=1,5 do calls[#calls+1]={remote="G.Buy",observed=true,clock=i,latency=0.2*i,settle=(i>=4) and 2 or 0.4,preState={Coins=100-10*(i-1)},stateDiff={Coins={before=100-10*(i-1),after=100-10*i}}} end
    calls[4].preState.Coins=77   -- co thu gi do doi 100-30=70 -> 77 giua lan 3 va 4
    local r=IN.runtime(calls,2)
    if r.samples~=5 or r.latency.median~=0.6 then return false,"latency" end
    if not r.unattributedDrift or r.unattributedDrift.mismatches~=1 then return false,"troi" end
    if not r.windowStillChanging or r.windowStillChanging.n~=2 then return false,"cua so" end
    local e=IN.runtime({},2)
    return e.samples==0 and e.notes[1]~=nil,"rong"
end)
RUM.Tests.add("intel.integrity: phat hien diff rong, lech preState, ket qua/diff mau thuan, do tre ngoai cua so",function()
    local calls={
        {remote="A",observed=true,preState={X=5},stateDiff={X={before=5,after=5}},outcome="state_changed",latency=0.3},
        {remote="B",observed=true,preState={X=5},stateDiff={X={before=9,after=10}},outcome="state_changed",latency=9},
        {remote="C",observed=true,stateDiff={},outcome="state_changed"},
        {remote="D",observed=true,preState={},stateDiff={Y={before=1,after=2}},outcome="no_change"},
    }
    local r=IN.integrity(calls,2)
    local have={} for _,i in ipairs(r.issues) do have[i.type]=i.count end
    for _,t in ipairs({"noop_diff","pre_state_mismatch","latency_out_of_window","missing_pre_state","outcome_without_diff","diff_without_outcome"}) do if not have[t] then return false,"thieu "..t end end
    local clean=IN.integrity({{remote="A",observed=true,preState={X=5},stateDiff={X={before=5,after=6}},outcome="state_changed"}},2)
    return clean.issueCount==0 and clean.score==1,"sach"
end)
RUM.Tests.add("intel.properties: lech kieu cung lop+thuoc tinh va doi tuong bien dong nhieu nhat",function()
    local objs={
        a={rec={className="Part",properties={Transparency=0.5}},changes=3,appearances=1,disappearances=0,log={{field="properties.Transparency"}}},
        b={rec={className="Part",properties={Transparency="nan"}},changes=0,appearances=1},
        c={rec={className="Part",properties={Transparency=0}},changes=7,appearances=2,disappearances=1},
    }
    local r=IN.properties(objs)
    if #r.typeInconsistent~=1 or r.typeInconsistent[1].property~="Transparency" then return false,"kieu" end
    if r.volatileObjects[1].key~="c" or r.volatileTotal~=2 then return false,"bien dong" end
    local q=IN.dataQuality({score=1},{unattributedDrift={share=0.5}},r)
    return q.level=="MEDIUM" and q.notes[1]~=nil,"chat luong "..tostring(q.level)
end)

-- ---------- 9) Quan sat giao tiep runtime (V10.6): chi doc calls/db.objects da thu, khong quet lai ----------
local function ck(c) return tonumber(c.clock) or tonumber(c.t) or 0 end
local function sortedObserved(calls)
    local list={}
    for _,c in ipairs(calls or {}) do if type(c)=="table" and c.observed==true then list[#list+1]=c end end
    table.sort(list,function(a,b) local x,y=ck(a),ck(b) if x~=y then return x<y end return (a.callIndex or 0)<(b.callIndex or 0) end)
    return list
end
-- Communication Analyzer: chat luong giao tiep theo tung remote
function IN.comm(calls)
    local list=sortedObserved(calls)
    local by,order={}, {}
    for _,c in ipairs(list) do
        local rm=tostring(c.remote)
        local x=by[rm]
        if not x then x={remote=rm,n=0,confounded=0,outcomes={},lat={},times={},args={},argsN=0,byArg={}};by[rm]=x;order[#order+1]=rm end
        x.n=x.n+1
        if c.concurrentCalls then x.confounded=x.confounded+1 end
        local oc=c.outcome or "unknown"
        x.outcomes[oc]=(x.outcomes[oc] or 0)+1
        if type(c.latency)=="number" then x.lat[#x.lat+1]=c.latency end
        x.times[#x.times+1]=ck(c)
        local a=tostring(c.argsText or ""):sub(1,60)
        local g=x.byArg[a]
        if not g then
            if x.argsN<30 then g={};x.byArg[a]=g;x.argsN=x.argsN+1 end
        end
        if g then g[oc]=true end
    end
    local out={}
    for _,rm in ipairs(order) do
        local x=by[rm]
        local flags={}
        local fail=(x.outcomes.failure_message or 0)
        local noch=(x.outcomes.no_change or 0)
        -- burst: so lan goi lon nhat trong cua so 1s
        local burst,j=0,1
        for i=1,#x.times do
            while x.times[i]-x.times[j]>1 do j=j+1 end
            if i-j+1>burst then burst=i-j+1 end
        end
        local span=x.times[#x.times]-x.times[1]
        if x.n>=4 and fail/x.n>=0.5 then flags[#flags+1]="high_failure" end
        if x.n>=6 and noch/x.n>=0.9 then flags[#flags+1]="no_visible_effect" end
        if burst>=5 then flags[#flags+1]="bursty" end
        local med=#x.lat>0 and median(x.lat) or nil
        if med and med>=1 then flags[#flags+1]="slow_effect" end
        if x.confounded/x.n>=0.3 then flags[#flags+1]="confounded" end
        local nondet=0
        for _,g in pairs(x.byArg) do local k=0 for _ in pairs(g) do k=k+1 end if k>1 then nondet=nondet+1 end end
        if nondet>0 then flags[#flags+1]="same_args_different_outcome" end
        local latShare=x.n>0 and #x.lat/x.n or 0
        local q=0.5*(1-x.confounded/x.n)+0.3*math.min(1,x.n/8)+0.2*latShare
        out[#out+1]={remote=rm,calls=x.n,outcomes=x.outcomes,failureRate=r2(fail/x.n),
            latencyMedian=med and r2(med) or nil,maxBurstPerSec=burst,
            ratePerMin=span>1 and r2(x.n/span*60) or nil,distinctArgs=x.argsN,nondeterministicArgs=nondet,
            quality=r2(q),flags=flags}
    end
    table.sort(out,function(a,b) if #a.flags~=#b.flags then return #a.flags>#b.flags end if a.calls~=b.calls then return a.calls>b.calls end return a.remote<b.remote end)
    local flagged=0 for _,o in ipairs(out) do if #o.flags>0 then flagged=flagged+1 end end
    return {status="OBSERVED_TELEMETRY",remotes=#out,flaggedRemotes=flagged,items=cap(out,12),
        note="Chất lượng suy ra từ telemetry hợp lệ trong cửa sổ quan sát; cờ là giả thuyết cần xác minh."}
end

-- Runtime Analyzer: dong thoi gian + chuoi su kien + chuoi gia tri theo khoa
function IN.timeline(calls)
    local list=sortedObserved(calls)
    local ev,gaps={}, {}
    local series={}
    local bigram,first={}, {}
    for i,c in ipairs(list) do
        local rm=tostring(c.remote)
        local keys={}
        if type(c.stateDiff)=="table" then
            for k,d in pairs(c.stateDiff) do
                keys[#keys+1]=k
                if type(d)=="table" and type(d.after)=="number" then
                    local s=series[k]
                    if not s then s={key=k,n=0,up=0,down=0,maxJump=0,first=d.before,last=d.after};series[k]=s end
                    s.n=s.n+1;s.last=d.after
                    if type(d.before)=="number" then
                        local dl=d.after-d.before
                        if dl>0 then s.up=s.up+1 elseif dl<0 then s.down=s.down+1 end
                        if math.abs(dl)>s.maxJump then s.maxJump=math.abs(dl) end
                    end
                end
            end
            table.sort(keys)
        end
        if #ev<30 then ev[#ev+1]={clock=ck(c),remote=rm,outcome=c.outcome,keys=cap(keys,4)} end
        first[rm]=(first[rm] or 0)+1
        local p=list[i-1]
        if p then
            local dt=ck(c)-ck(p)
            if dt>5 and #gaps<5 then gaps[#gaps+1]={afterClock=ck(p),seconds=r2(dt)} end
            if dt<=3 then
                local b=tostring(p.remote).."→"..rm
                bigram[b]=(bigram[b] or 0)+1
            end
        end
    end
    local seqs={}
    for b,n in pairs(bigram) do
        local a=b:match("^(.-)→")
        if n>=3 then seqs[#seqs+1]={sequence=b,count=n,probability=r2(n/(first[a] or n))} end
    end
    table.sort(seqs,function(x,y) if x.count~=y.count then return x.count>y.count end return x.sequence<y.sequence end)
    local ser={}
    for _,s in pairs(series) do
        local shape="mixed"
        if s.down==0 and s.up>0 then shape="increasing" elseif s.up==0 and s.down>0 then shape="decreasing" elseif s.up==0 and s.down==0 then shape="flat" end
        ser[#ser+1]={key=s.key,changes=s.n,shape=shape,first=s.first,last=s.last,maxJump=r2(s.maxJump)}
    end
    table.sort(ser,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
    local total=#list>1 and (ck(list[#list])-ck(list[1])) or 0
    return {status="OBSERVED_TIMELINE",events=#list,durationSeconds=r2(total),idleGaps=gaps,keySeries=cap(ser,10),frequentSequences=cap(seqs,8),firstEvents=ev}
end

-- Data Correlation (muc goi): remote nao doi khoa nao, ty le, de lien ket cau truc <-> su kien <-> ket qua
function IN.correlate(calls)
    local list=sortedObserved(calls)
    local tot,hit={}, {}
    local effectless={}
    for _,c in ipairs(list) do
        if not c.concurrentCalls then
            local rm=tostring(c.remote)
            tot[rm]=(tot[rm] or 0)+1
            local any=false
            if type(c.stateDiff)=="table" then
                for k,d in pairs(c.stateDiff) do
                    any=true
                    local g=rm.."|"..k
                    hit[g]=(hit[g] or 0)+1
                end
            end
            if not any then effectless[rm]=(effectless[rm] or 0)+1 end
        end
    end
    local pairsOut={}
    for g,h in pairs(hit) do
        local rm,k=g:match("^(.-)|(.*)$")
        if h>=3 then pairsOut[#pairsOut+1]={remote=rm,key=k,hits=h,calls=tot[rm],rate=r2(h/tot[rm])} end
    end
    table.sort(pairsOut,function(a,b) if a.rate~=b.rate then return a.rate>b.rate end if a.hits~=b.hits then return a.hits>b.hits end return a.remote..a.key<b.remote..b.key end)
    local silent={}
    for rm,n in pairs(tot) do if n>=4 and (effectless[rm] or 0)==n then silent[#silent+1]=rm end end
    table.sort(silent)
    return {status="HYPOTHESIS",links=cap(pairsOut,12),remotesWithoutStateEffect=cap(silent,8),
        note="Tương quan trong cửa sổ quan sát, chưa phải quan hệ nhân quả."}
end

-- Error Intelligence (muc thong bao loi): phan loai thong bao that bai theo tu khoa va remote
local ERR_CLASSES={
    {"cooldown",{"cooldown","too fast","wait","slow down","chờ","quá nhanh"}},
    {"insufficient",{"not enough","insufficient","afford","can't afford","cannot afford","không đủ","thiếu"}},
    {"locked",{"locked","level","require","unlock","chưa mở","yêu cầu"}},
    {"permission",{"permission","not allowed","forbidden","denied","không được phép"}},
    {"capacity",{"full","inventory","max","limit","đầy","tối đa"}},
    {"invalid",{"invalid","error","wrong","not found","unknown","không hợp lệ"}},
}
function IN.errors(calls)
    local by,total={}, 0
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.observed==true and type(c.notices)=="table" then
            for _,n in ipairs(c.notices) do
                if type(n)=="table" and n.kind=="failure" and type(n.text)=="string" then
                    total=total+1
                    local low=n.text:lower()
                    local cls="other"
                    for _,def in ipairs(ERR_CLASSES) do
                        local hitc=false
                        for _,w in ipairs(def[2]) do if low:find(w,1,true) then hitc=true;break end end
                        if hitc then cls=def[1];break end
                    end
                    local rm=tostring(c.remote)
                    local g=cls.."|"..rm
                    local x=by[g]
                    if not x then x={class=cls,remote=rm,count=0,example=n.text:sub(1,80)};by[g]=x end
                    x.count=x.count+1
                end
            end
        end
    end
    local list,classes={}, {}
    for _,x in pairs(by) do list[#list+1]=x;classes[x.class]=(classes[x.class] or 0)+x.count end
    table.sort(list,function(a,b) if a.count~=b.count then return a.count>b.count end return a.class..a.remote<b.class..b.remote end)
    return {status="HYPOTHESIS",failureNotices=total,byClass=classes,items=cap(list,10),
        note="Phân loại bằng từ khóa trên thông báo hiển thị; không thay thế việc xem điều kiện thật trong mã."}
end

-- Explorer: cay doi tuong, thong ke lop/phan loai, tim kiem; quan he = cha-con va anh em (khong suy dien tham chieu)
local function splitPath(key)
    local base=tostring(key):gsub("#%d+$","")
    local parts={}
    for p in base:gmatch("[^%.]+") do parts[#parts+1]=p end
    return parts
end
function IN.explorer(objects,opts)
    opts=opts or {}
    local classes,cats,depthHist={}, {}, {}
    local childCount={}
    local n,maxDepth=0,0
    for key,o in pairs(objects or {}) do
        if type(o)=="table" then
            n=n+1
            local rec=type(o.rec)=="table" and o.rec or {}
            local cls=rec.className or "?"
            classes[cls]=(classes[cls] or 0)+1
            local cat=rec.category or "?"
            cats[cat]=(cats[cat] or 0)+1
            local parts=splitPath(key)
            local d=#parts
            if d>maxDepth then maxDepth=d end
            depthHist[d]=(depthHist[d] or 0)+1
            if d>1 then
                local parent=table.concat(parts,".",1,d-1)
                childCount[parent]=(childCount[parent] or 0)+1
            end
        end
    end
    local cl={}
    for k,v in pairs(classes) do cl[#cl+1]={class=k,count=v} end
    table.sort(cl,function(a,b) if a.count~=b.count then return a.count>b.count end return a.class<b.class end)
    local wide={}
    for k,v in pairs(childCount) do wide[#wide+1]={path=k,children=v} end
    table.sort(wide,function(a,b) if a.children~=b.children then return a.children>b.children end return a.path<b.path end)
    return {status="OBSERVED_STRUCTURE",objects=n,maxDepth=maxDepth,categories=cats,topClasses=cap(cl,10),widestParents=cap(wide,8)}
end
function IN.search(objects,query,limit)
    local q=tostring(query or ""):lower()
    local out={}
    if q=="" then return out end
    local keys={}
    for k in pairs(objects or {}) do keys[#keys+1]=k end
    table.sort(keys)
    for _,k in ipairs(keys) do
        local o=objects[k]
        local rec=type(o)=="table" and type(o.rec)=="table" and o.rec or {}
        local hay=(tostring(k).." "..tostring(rec.className or "").." "..tostring(rec.category or "")):lower()
        if hay:find(q,1,true) then
            out[#out+1]={key=k,class=rec.className,category=rec.category,changes=o.changes}
            if #out>=(limit or 20) then break end
        end
    end
    return out
end
-- cay dang van ban (gioi han do sau va so dong de khong ton RAM/UI)
function IN.treeText(objects,maxDepth,maxLines)
    maxDepth=maxDepth or 3;maxLines=maxLines or 60
    local root={kids={},n=0}
    for key in pairs(objects or {}) do
        local node=root
        for i,p in ipairs(splitPath(key)) do
            if i>maxDepth then break end
            local kd=node.kids[p]
            if not kd then kd={kids={},n=0,name=p};node.kids[p]=kd end
            kd.n=kd.n+1
            node=kd
        end
    end
    local lines={}
    local function walk(node,depth)
        local names={}
        for nm in pairs(node.kids) do names[#names+1]=nm end
        table.sort(names)
        for _,nm in ipairs(names) do
            if #lines>=maxLines then return end
            local kd=node.kids[nm]
            lines[#lines+1]=string.rep("  ",depth)..nm.." ("..kd.n..")"
            walk(kd,depth+1)
        end
    end
    walk(root,0)
    if #lines>=maxLines then lines[#lines+1]="…" end
    return table.concat(lines,"\n")
end

-- Change Tracker: dau van tay doi tuong giua cac phien (khoa bam 31-bit, toi da 5000 doi tuong; chi giu 2 phien).
-- Thuoc tinh nao doi lay tu nhat ky o.log cua Master DB (chi co khi thay doi nam trong gioi han nhat ky).
local FP_CAP=5000
local NAME_KEEP=300
local function ser(v,depth)
    depth=depth or 0
    local t=type(v)
    if t=="table" then
        if depth>3 then return "{..}" end
        local ks={}
        for k in pairs(v) do ks[#ks+1]=tostring(k) end
        table.sort(ks)
        local parts={}
        for _,k in ipairs(ks) do parts[#parts+1]=k.."="..ser(v[k] ~= nil and v[k] or v[tonumber(k)],depth+1) end
        return "{"..table.concat(parts,",").."}"
    end
    return tostring(v)
end
local function h31(s)
    local h=5381
    for i=1,#s do h=(h*33+s:byte(i))%2147483647 end
    return h
end
local function brief(v) return ser(v):sub(1,40) end
function IN.changeTrack(ledger,sid,ver,objects)
    if type(ledger)~="table" then return {status="UNAVAILABLE",reason="no_ledger"} end
    local keys={}
    for k,o in pairs(objects or {}) do if type(o)=="table" and type(o.rec)=="table" then keys[#keys+1]=k end end
    table.sort(keys)
    local truncated=#keys>FP_CAP
    local cur,names,nameCur,seq={}, {}, {}, 0
    for i=1,math.min(#keys,FP_CAP) do
        local k=keys[i]
        local o=objects[k]
        local rec=o.rec
        local hk=tostring(h31(k))
        cur[hk]=h31((rec.className or "?").."|"..ser(rec.properties).."|"..ser(rec.attributes).."|"..ser(rec.tags))
        nameCur[hk]=k
        if i<=NAME_KEEP then names[hk]=k end
        if type(o.last)=="number" and o.last>seq then seq=o.last end
    end
    local oc=ledger.objCur
    if type(oc)=="table" and oc.sid~=sid then ledger.objPrev=oc end
    ledger.objCur={sid=sid,ver=ver,fp=cur,names=names,seq=seq,truncated=truncated or nil}
    local pv=ledger.objPrev
    if type(pv)~="table" or type(pv.fp)~="table" then
        return {status="BASELINE",objects=#keys,note="Phiên đầu tiên: chưa có phiên trước để so sánh."}
    end
    local added,removed,changed,same={}, {}, {}, 0
    for hk,f in pairs(cur) do
        local pf=pv.fp[hk]
        if pf==nil then added[#added+1]=hk elseif pf~=f then changed[#changed+1]=hk else same=same+1 end
    end
    for hk in pairs(pv.fp) do if cur[hk]==nil then removed[#removed+1]=hk end end
    local function nm(hk,map) return map[hk] or ("#"..hk) end
    local function sortedNames(list,map)
        local o={}
        for i,hk in ipairs(list) do o[i]=nm(hk,map) end
        table.sort(o)
        return o
    end
    local addN=sortedNames(added,nameCur)
    local remN=sortedNames(removed,pv.names or {})
    local chN=sortedNames(changed,nameCur)
    -- thuoc tinh nao doi (tu nhat ky Master): chi xet toi da 300 doi tuong doi
    local byProp,withDetail,detail,detailN={}, 0,{}, 0
    local pvSeq=tonumber(pv.seq) or 0
    for i,k in ipairs(chN) do
        if i>300 then break end
        local o=objects[k]
        if o and type(o.log)=="table" then
            local fields={}
            for _,entry in ipairs(o.log) do
                if (tonumber(entry.scan) or 0)>pvSeq and type(entry.fields)=="table" then
                    for _,f in ipairs(entry.fields) do
                        local name=tostring(f.field):gsub("^properties%.","")
                        byProp[name]=(byProp[name] or 0)+1
                        if #fields<4 then fields[#fields+1]={field=tostring(f.field),before=brief(f.before),after=brief(f.after)} end
                    end
                end
            end
            if #fields>0 then
                withDetail=withDetail+1
                if detailN<8 then detailN=detailN+1;detail[detailN]={key=k,fields=fields} end
            end
        end
    end
    local bp={}
    for name,n in pairs(byProp) do bp[#bp+1]={property=name,count=n} end
    table.sort(bp,function(a,b) if a.count~=b.count then return a.count>b.count end return a.property<b.property end)
    local out={status="OBSERVED_DIFF",previousSession=pv.sid,previousVersion=pv.ver,versionChanged=pv.ver~=nil and ver~=nil and pv.ver~=ver or nil,
        added=#added,removed=#removed,changed=#changed,unchanged=same,
        examples={added=cap(addN,5),removed=cap(remN,5),changed=cap(chN,5)},
        byProperty=cap(bp,8),changedWithDetail=withDetail,detail=detail,
        truncated=(truncated or pv.truncated) or nil,
        note="Dấu vân tay dùng khóa băm 31 bit (va chạm rất hiếm nhưng có thể); chi tiết thuộc tính chỉ có khi thay đổi còn nằm trong nhật ký Master."}
    ledger.changeHistory=ledger.changeHistory or {}
    local h=ledger.changeHistory
    local last=h[#h]
    local rec={sid=sid,prev=pv.sid,added=#added,removed=#removed,changed=#changed}
    if last and last.sid==sid then h[#h]=rec else h[#h+1]=rec end
    while #h>10 do table.remove(h,1) end
    out.history=cap(h,10)
    return out
end

-- Explorer nang cao: tham chieu that giua doi tuong (ObjectValue/InstanceRef) va script -> remote, require tu lop source da doc
function IN.references(objects,src)
    src=type(src)=="table" and src or {}
    local have={}
    for k in pairs(objects or {}) do have[(tostring(k):gsub("#%d+$",""))]=true end
    local edges,kinds,targets,dangling={}, {}, {}, 0
    local function add(kind,from,to,extra)
        kinds[kind]=(kinds[kind] or 0)+1
        targets[to]=(targets[to] or 0)+1
        if #edges<60 then
            local e={kind=kind,from=from,to=to}
            for k,v in pairs(extra or {}) do e[k]=v end
            edges[#edges+1]=e
        end
    end
    local keys={}
    for k in pairs(objects or {}) do keys[#keys+1]=k end
    table.sort(keys)
    local remotesInTree={}
    for _,key in ipairs(keys) do
        local o=objects[key]
        local rec=type(o)=="table" and type(o.rec)=="table" and o.rec or {}
        if rec.category=="Remote" then remotesInTree[#remotesInTree+1]=lastSeg((tostring(key):gsub("#%d+$",""))) end
        if type(rec.properties)=="table" then
            for p,v in pairs(rec.properties) do
                if type(v)=="table" and v.type=="InstanceRef" and type(v.path)=="string" then
                    local ok=have[v.path]==true
                    if not ok then dangling=dangling+1 end
                    add("object_ref",key,v.path,{property=p,resolved=ok})
                end
            end
        end
    end
    local rmNames={}
    for rm in pairs(src.remoteUsage or {}) do rmNames[#rmNames+1]=rm end
    table.sort(rmNames)
    for _,rm in ipairs(rmNames) do
        local u=src.remoteUsage[rm]
        for _,sp in ipairs(type(u)=="table" and u.scripts or {}) do add("script_remote",sp,rm,{methods=u.methods}) end
    end
    for _,e in ipairs(src.requireEdges or {}) do if type(e)=="table" then add("script_require",tostring(e.from),tostring(e.to)) end end
    local hubs={}
    for to,n in pairs(targets) do hubs[#hubs+1]={target=to,referencedBy=n} end
    table.sort(hubs,function(a,b) if a.referencedBy~=b.referencedBy then return a.referencedBy>b.referencedBy end return a.target<b.target end)
    local orphan={}
    if next(src.remoteUsage or {})~=nil then
        for _,rm in ipairs(remotesInTree) do if not (src.remoteUsage or {})[rm] then orphan[#orphan+1]=rm end end
        table.sort(orphan)
    end
    return {status="OBSERVED_STRUCTURE",counts=kinds,danglingObjectRefs=dangling,hubs=cap(hubs,8),edges=cap(edges,20),
        remotesWithoutSourceRef=cap(orphan,8),remotesWithoutSourceRefTotal=#orphan,
        note="Tham chiếu script→remote chỉ có từ script client đọc được qua decompile; remote không thấy trong mã client có thể do script server (không đọc được) nên không kết luận là thừa."}
end

RUM.Tests.add("intel.giao tiep: co chat luong, ca lap, that bai cao, cung tham so khac ket qua",function()
    local calls={}
    for i=1,6 do calls[#calls+1]={remote="G.Fail",observed=true,clock=i*0.1,outcome="failure_message",argsText="1",latency=0.1,notices={{kind="failure",text="Not enough coins"}}} end
    for i=1,4 do calls[#calls+1]={remote="G.Mix",observed=true,clock=10+i*5,outcome=(i%2==0) and "state_changed" or "no_change",argsText="same",stateDiff=(i%2==0) and {Coins={before=1,after=2}} or {}} end
    local r=IN.comm(calls)
    local by={} for _,x in ipairs(r.items) do by[x.remote]=x end
    local f=by["G.Fail"]
    local function has(x,fl) for _,y in ipairs(x.flags) do if y==fl then return true end end return false end
    if not (has(f,"high_failure") and has(f,"bursty")) then return false,"fail/burst" end
    if not has(by["G.Mix"],"same_args_different_outcome") then return false,"nondet" end
    local er=IN.errors(calls)
    return er.byClass.insufficient==6,"phan loai loi"
end)
RUM.Tests.add("intel.dong thoi gian + tuong quan: chuoi, khoang lang, lien ket remote-khoa",function()
    local calls={}
    for i=1,5 do
        calls[#calls+1]={remote="G.A",observed=true,clock=i*2,outcome="state_changed",stateDiff={Coins={before=100-i,after=99-i}}}
        calls[#calls+1]={remote="G.B",observed=true,clock=i*2+1,outcome="no_change",stateDiff={}}
    end
    calls[#calls+1]={remote="G.A",observed=true,clock=60,outcome="no_change",stateDiff={}}
    local t=IN.timeline(calls)
    if t.keySeries[1].shape~="decreasing" or #t.idleGaps<1 then return false,"chuoi" end
    local ok=false
    for _,s in ipairs(t.frequentSequences) do if s.sequence=="G.A→G.B" and s.count==5 then ok=true end end
    if not ok then return false,"bigram" end
    local c=IN.correlate(calls)
    return c.links[1].remote=="G.A" and c.links[1].key=="Coins" and c.remotesWithoutStateEffect[1]=="G.B","lien ket"
end)
RUM.Tests.add("intel.explorer + tim kiem + cay + theo doi thay doi giua cac phien",function()
    local objs={
        ["Workspace.Shop.Door#1"]={rec={className="Part",category="Other",properties={Size=1}},changes=0},
        ["Workspace.Shop.Sign#1"]={rec={className="Part",category="Other",properties={Size=2}},changes=0},
        ["ReplicatedStorage.Remotes.Buy#1"]={rec={className="RemoteEvent",category="Remote"},changes=0},
    }
    local e=IN.explorer(objs)
    if e.objects~=3 or e.topClasses[1].class~="Part" or e.widestParents[1].path~="Workspace.Shop" then return false,"explorer" end
    if #IN.search(objs,"remote")~=1 then return false,"tim" end
    local tx=IN.treeText(objs,3,20)
    if not tx:find("Shop (2)",1,true) then return false,"cay" end
    local L={}
    local b=IN.changeTrack(L,"S1",5,objs)
    if b.status~="BASELINE" then return false,"baseline" end
    objs["Workspace.Shop.Door#1"].rec.properties.Size=9
    objs["Workspace.Shop.New#1"]={rec={className="Part",category="Other"},changes=0}
    objs["ReplicatedStorage.Remotes.Buy#1"]=nil
    local d=IN.changeTrack(L,"S2",6,objs)
    if d.added~=1 or d.removed~=1 or d.changed~=1 or d.unchanged~=1 or not d.versionChanged then return false,"diff "..d.added..d.removed..d.changed end
    local d2=IN.changeTrack(L,"S2",6,objs)   -- cung phien: so voi phien truoc, khong doi
    return d2.previousSession=="S1" and #L.changeHistory==1,"cung phien"
end)
RUM.Tests.add("intel.thay doi theo thuoc tinh + tham chieu doi tuong/script/remote",function()
    local objs={
        ["W.A#1"]={rec={className="Part",properties={Size=1,Transparency=0}},last=1,log={}},
        ["W.B#1"]={rec={className="ObjectValue",category="Value",properties={Value={type="InstanceRef",path="W.A"}}},last=1,log={}},
        ["W.C#1"]={rec={className="ObjectValue",category="Value",properties={Value={type="InstanceRef",path="W.Gone"}}},last=1,log={}},
        ["R.Buy#1"]={rec={className="RemoteEvent",category="Remote"},last=1,log={}},
        ["R.Idle#1"]={rec={className="RemoteEvent",category="Remote"},last=1,log={}},
    }
    local L={}
    IN.changeTrack(L,"S1",1,objs)
    objs["W.A#1"].rec.properties.Transparency=0.7
    objs["W.A#1"].last=3
    objs["W.A#1"].log={{scan=3,fields={{field="properties.Transparency",before=0,after=0.7}}}}
    local d=IN.changeTrack(L,"S2",1,objs)
    if d.changed~=1 or d.byProperty[1].property~="Transparency" or d.detail[1].fields[1].after~="0.7" then return false,"thuoc tinh" end
    local rm={}
    local r=IN.references(objs,{remoteUsage={Buy={scripts={"S.Shop"},methods={FireServer=2}}},requireEdges={{from="S.Shop",to="Util"}}})
    if r.counts.object_ref~=2 or r.danglingObjectRefs~=1 or r.counts.script_remote~=1 or r.counts.script_require~=1 then return false,"tham chieu" end
    return r.remotesWithoutSourceRef[1]=="Idle" and r.remotesWithoutSourceRefTotal==1,"remote mo coi"
end)
RUM.Tests.add("intel.cua so thich nghi duoc tinh vao runtime: keo dai/rut ngan/chua on dinh",function()
    local calls={
        {remote="A",observed=true,clock=1,window=1.2,settle=0.4,latency=0.2,preState={},stateDiff={}},
        {remote="A",observed=true,clock=2,window=4,settle=3.8,settleOpen=true,latency=0.2,preState={},stateDiff={}},
        {remote="A",observed=true,clock=3,window=2,settle=0.6,latency=0.2,preState={},stateDiff={}},
    }
    local r=IN.runtime(calls,4)
    if r.adaptiveWindow.extended~=1 or r.adaptiveWindow.shortened~=1 then return false,"cua so" end
    if r.windowStillChanging.n~=1 then return false,"chua on dinh" end
    local ig=IN.integrity(calls,4)
    return ig.issueCount>=0,"integrity"
end)

-- ---------- 10) Hanh vi theo thoi gian, chuoi trang thai, chi tiet lan goi (V10.7) ----------
local function down(vals,n)
    if #vals<=n then local o={} for i,v in ipairs(vals) do o[i]=v end return o end
    local o={}
    for i=1,n do o[i]=vals[math.ceil(i*#vals/n)] end
    return o
end
-- Chu ky: khoa trang thai doi deu dan khong do lan goi; remote chi thanh cong trong khoang sau su kien chu ky; ty le thanh cong doi theo thoi gian chay
function IN.periodic(ST,calls)
    local obs=sortedObserved(calls)
    local byKey,minC,maxC={}, math.huge,-math.huge
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" and not e.ui and not e.noisy and type(e.c)=="number" and e.k then
            local l=byKey[e.k]
            if not l then l={};byKey[e.k]=l end
            l[#l+1]=e.c
            if e.c<minC then minC=e.c end
            if e.c>maxC then maxC=e.c end
        end
    end
    for _,c in ipairs(obs) do
        local t=ck(c)
        if t<minC then minC=t end
        if t>maxC then maxC=t end
    end
    local duration=(maxC>minC) and (maxC-minC) or 0
    local function lastCallBefore(t)
        local res
        for i=#obs,1,-1 do if ck(obs[i])<=t then res=obs[i];break end end
        return res
    end
    local periodic,evByKey={}, {}
    local keys={}
    for k in pairs(byKey) do keys[#keys+1]=k end
    table.sort(keys)
    for _,k in ipairs(keys) do
        local ts=byKey[k]
        table.sort(ts)
        if #ts>=5 then
            local iv={}
            for i=2,#ts do iv[#iv+1]=ts[i]-ts[i-1] end
            local mean=0 for _,v in ipairs(iv) do mean=mean+v end
            mean=mean/#iv
            local var=0 for _,v in ipairs(iv) do var=var+(v-mean)^2 end
            local sd=math.sqrt(var/#iv)
            local cv=mean>0 and sd/mean or math.huge
            if mean>=1 and cv<=0.2 then
                local un=0
                for _,t in ipairs(ts) do
                    local c=lastCallBefore(t)
                    if not c or t-ck(c)>4.5 then un=un+1 end
                end
                periodic[#periodic+1]={key=k,events=#ts,periodSeconds=r2(median(iv)),jitter=r2(cv),unattributedShare=r2(un/#ts),
                    cycles=duration>0 and r2(duration/mean) or nil}
                evByKey[k]=ts
            end
        end
    end
    table.sort(periodic,function(a,b) if a.unattributedShare~=b.unattributedShare then return a.unattributedShare>b.unattributedShare end return a.key<b.key end)
    -- remote chi thanh cong trong khoang sau su kien chu ky
    local gated={}
    local byRemote={}
    for _,c in ipairs(obs) do
        if not c.concurrentCalls then
            local rm=tostring(c.remote)
            local l=byRemote[rm]
            if not l then l={};byRemote[rm]=l end
            l[#l+1]=c
        end
    end
    local rmNames={}
    for rm in pairs(byRemote) do rmNames[#rmNames+1]=rm end
    table.sort(rmNames)
    local shifts={}
    for _,rm in ipairs(rmNames) do
        local l=byRemote[rm]
        local hits,misses={}, {}
        for _,c in ipairs(l) do
            if c.outcome=="state_changed" then hits[#hits+1]=c elseif c.outcome=="no_change" or c.outcome=="failure_message" then misses[#misses+1]=c end
        end
        if #hits>=4 and #misses>=4 then
            for _,p in ipairs(periodic) do
                if p.unattributedShare>=0.6 then
                    local ts=evByKey[p.key]
                    local function since(c)
                        local t=ck(c)
                        local best
                        for _,x in ipairs(ts) do if x<=t then best=x else break end end
                        return best and (t-best) or nil
                    end
                    local hs,ms={}, {}
                    for _,c in ipairs(hits) do local s=since(c);if s then hs[#hs+1]=s end end
                    for _,c in ipairs(misses) do local s=since(c);if s then ms[#ms+1]=s end end
                    if #hs>=4 and #ms>=4 then
                        local hMax,mMin=-math.huge,math.huge
                        for _,v in ipairs(hs) do if v>hMax then hMax=v end end
                        for _,v in ipairs(ms) do if v<mMin then mMin=v end end
                        local hMin,mMax=math.huge,-math.huge
                        for _,v in ipairs(hs) do if v<hMin then hMin=v end end
                        for _,v in ipairs(ms) do if v>mMax then mMax=v end end
                        if hMax<mMin then
                            gated[#gated+1]={remote=rm,key=p.key,pattern="thành công chỉ trong "..r2(hMax).."s đầu sau sự kiện",hits=#hs,misses=#ms,hitMaxSince=r2(hMax),missMinSince=r2(mMin)}
                        elseif hMin>mMax then
                            gated[#gated+1]={remote=rm,key=p.key,pattern="thành công chỉ khi đã qua "..r2(hMin).."s sau sự kiện",hits=#hs,misses=#ms,hitMinSince=r2(hMin),missMaxSince=r2(mMax)}
                        end
                    end
                end
            end
        end
        -- ty le thanh cong doi theo thoi gian chay (nua dau vs nua sau)
        local n=#l
        if n>=10 then
            local function rate(a,b)
                local h,t=0,0
                for i=a,b do t=t+1;if l[i].outcome=="state_changed" then h=h+1 end end
                return t>0 and h/t or 0
            end
            local half=n//2
            local r1,r2v=rate(1,half),rate(half+1,n)
            if math.abs(r1-r2v)>=0.5 then shifts[#shifts+1]={remote=rm,firstHalf=r2(r1),secondHalf=r2(r2v),calls=n} end
        end
    end
    return {status="HYPOTHESIS",observedSeconds=r2(duration),observableMaxPeriod=duration>0 and r2(duration/5) or nil,
        periodicKeys=cap(periodic,8),timeGated=cap(gated,6),hitRateShift=cap(shifts,6),
        note="Cần ≥5 chu kỳ trong thời gian quan sát; chu kỳ dài hơn observableMaxPeriod không thể phát hiện. Tương quan thời gian, chưa phải nhân quả."}
end

-- Chuoi gia tri khoa trang thai theo thoi gian (cho sparkline)
function IN.stateSeries(ST)
    local by={}
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" and e.k and not e.ui and type(e.to)=="number" and e.to==e.to then
            local s=by[e.k]
            if not s then s={key=e.k,vals={},first=type(e.from)=="number" and e.from or e.to};by[e.k]=s end
            s.vals[#s.vals+1]=e.to
        end
    end
    local list={}
    for _,s in pairs(by) do
        if #s.vals>=3 then
            local mn,mx=math.huge,-math.huge
            for _,v in ipairs(s.vals) do if v<mn then mn=v end if v>mx then mx=v end end
            list[#list+1]={key=s.key,changes=#s.vals,first=s.first,last=s.vals[#s.vals],min=mn,max=mx,spark=down(s.vals,24)}
        end
    end
    table.sort(list,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
    return {status="OBSERVED_TIMELINE",items=cap(list,8)}
end

-- Chi tiet cac lan goi gan nhat cua tung remote (de giao dien xem khi nhan vao remote)
function IN.remoteDetails(calls,maxRemotes,perRemote)
    maxRemotes=maxRemotes or 8;perRemote=perRemote or 10
    local list=sortedObserved(calls)
    local by,order={}, {}
    for _,c in ipairs(list) do
        local rm=tostring(c.remote)
        local l=by[rm]
        if not l then l={};by[rm]=l;order[#order+1]=rm end
        l[#l+1]=c
    end
    table.sort(order,function(a,b) if #by[a]~=#by[b] then return #by[a]>#by[b] end return a<b end)
    local out={}
    for i=1,math.min(maxRemotes,#order) do
        local rm=order[i]
        local l=by[rm]
        local rows={}
        for j=math.max(1,#l-perRemote+1),#l do
            local c=l[j]
            local diff={}
            if type(c.stateDiff)=="table" then
                local ks={}
                for k in pairs(c.stateDiff) do ks[#ks+1]=k end
                table.sort(ks)
                for _,k in ipairs(ks) do
                    if #diff<3 then
                        local d=c.stateDiff[k]
                        if type(d)=="table" then diff[#diff+1]=tostring(k)..": "..tostring(d.before).."→"..tostring(d.after) end
                    end
                end
            end
            local note
            for _,n in ipairs(type(c.notices)=="table" and c.notices or {}) do if type(n)=="table" and n.kind=="failure" then note=tostring(n.text):sub(1,60);break end end
            rows[#rows+1]={clock=ck(c),args=tostring(c.argsText or ""):sub(1,50),outcome=c.outcome,latency=c.latency,window=c.window,stillChanging=c.settleOpen,diff=diff,failure=note,confounded=c.concurrentCalls}
        end
        out[rm]={total=#l,shown=#rows,calls=rows}
    end
    return out
end

RUM.Tests.add("intel.chu ky: khoa doi deu khong do lan goi; remote chi thanh cong sau su kien; ty le doi theo thoi gian",function()
    local ST={log={}}
    for i=1,8 do ST.log[#ST.log+1]={c=i*10,k="Event",from=i-1,to=i} end
    local calls={}
    -- 10 lan goi: thanh cong khi cach su kien 1s, that bai khi 3s
    for i=1,5 do
        calls[#calls+1]={remote="G.Claim",observed=true,clock=i*10+1,outcome="state_changed",stateDiff={X={before=0,after=1}}}
        calls[#calls+1]={remote="G.Claim",observed=true,clock=i*10+3,outcome="no_change",stateDiff={}}
    end
    local r=IN.periodic(ST,calls)
    local p=r.periodicKeys[1]
    if not p or p.key~="Event" or p.periodSeconds~=10 or p.unattributedShare<0.6 then return false,"chu ky" end
    local g=r.timeGated[1]
    if not g or g.remote~="G.Claim" or not g.pattern:find("đầu",1,true) then return false,"cong thoi gian" end
    local rnd={log={}}
    for i=1,8 do rnd.log[#rnd.log+1]={c=i*10+(i%3)*4,k="Rand",from=i,to=i+1} end
    if #IN.periodic(rnd,{}).periodicKeys~=0 then return false,"khong deu khong duoc bao chu ky" end
    local c2={}
    for i=1,12 do c2[#c2+1]={remote="G.Roll",observed=true,clock=i,outcome=(i<=6) and "state_changed" or "no_change",stateDiff={}} end
    return #IN.periodic({log={}},c2).hitRateShift==1,"doi theo thoi gian"
end)
RUM.Tests.add("intel.chuoi trang thai + chi tiet lan goi cho giao dien",function()
    local ST={log={}}
    for i=1,40 do ST.log[#ST.log+1]={c=i,k="Coins",from=i,to=i+1} end
    ST.log[#ST.log+1]={c=50,k="UiOnly",from=1,to=2,ui=true}
    local s=IN.stateSeries(ST)
    if #s.items~=1 or #s.items[1].spark~=24 or s.items[1].last~=41 or s.items[1].min~=2 then return false,"chuoi" end
    local calls={}
    for i=1,15 do calls[#calls+1]={remote="G.Buy",observed=true,clock=i,outcome="state_changed",argsText="x"..i,stateDiff={Coins={before=i,after=i+1}},window=1.2,notices={}} end
    calls[#calls+1]={remote="G.Ping",observed=true,clock=20,outcome="failure_message",stateDiff={},notices={{kind="failure",text="Not enough"}}}
    local d=IN.remoteDetails(calls,8,10)
    if d["G.Buy"].total~=15 or d["G.Buy"].shown~=10 or d["G.Buy"].calls[10].args~="x15" then return false,"chi tiet" end
    return d["G.Ping"].calls[1].failure=="Not enough" and d["G.Buy"].calls[1].diff[1]=="Coins: 6→7","that bai"
end)

RUM.Tests.add("util.sharedReader: nhieu nguoi doc cung luc dung chung 1 lan doc; moc moi hon thi doc lai",function()
    local now,reads=0,0
    local R=RUM.Util.sharedReader(function() reads=reads+1;return {n=reads} end,function() return now end,0.18)
    R.seed({n=0},0)
    now=0.1
    local a=R.get(0)          -- cach 0.1s, moc 0 >= 0: dung chung
    local b=R.get(0.05)       -- quan sat bat dau sau thoi diem doc => phai doc lai
    now=0.3
    local c=R.get(0.1)        -- da qua 0.18s => doc lai
    local d=R.get(0.1)
    return a.n==0 and b.n==1 and c.n==2 and d.n==2 and R.shared==2 and R.taken==3 and reads==2,"chia se "..tostring(R.shared)..","..tostring(R.taken)..","..reads
end)

-- ---------- 11) Coverage / Truy vet / Tien hoa giao thuc / Doi chung nhan qua / Replay (V10.8) ----------
-- Coverage Intelligence: do phu cua du lieu quan sat; chi noi ve phan client nhin thay
function IN.coverage(db,calls,ST,snap,deepCov)
    local objs,byCat,cls={}, {}, {}
    local nObj,slots=0,0
    for _,o in pairs(db and db.objects or {}) do
        if type(o)=="table" and type(o.rec)=="table" then
            nObj=nObj+1
            local rec=o.rec
            local cat=rec.category or "?"
            byCat[cat]=(byCat[cat] or 0)+1
            local c=cls[rec.className or "?"]
            if not c then c={n=0,withProps=0};cls[rec.className or "?"]=c end
            c.n=c.n+1
            if type(rec.properties)=="table" and next(rec.properties)~=nil then
                c.withProps=c.withProps+1
                for _ in pairs(rec.properties) do slots=slots+1 end
            end
        end
    end
    local inconsistent={}
    for name,c in pairs(cls) do
        if c.withProps>0 and c.withProps<c.n then inconsistent[#inconsistent+1]={class=name,total=c.n,withProperties=c.withProps} end
    end
    table.sort(inconsistent,function(a,b) local x,y=a.total-a.withProperties,b.total-b.withProperties if x~=y then return x>y end return a.class<b.class end)
    -- su kien
    local total,observed,valid,confounded,skips=0,0,0,0,{}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" then
            total=total+1
            if c.observed==true then
                observed=observed+1
                if c.concurrentCalls then confounded=confounded+1 else valid=valid+1 end
            elseif c.outcome=="not_observed" then
                local why=tostring(c.skipReason or "unknown")
                skips[why]=(skips[why] or 0)+1
            end
        end
    end
    -- state
    local nKeys,activeKeys=0,0
    for _,k in pairs(ST and ST.keys or {}) do
        nKeys=nKeys+1
        if type(k)=="table" and (k.changes or 0)>=3 then activeKeys=activeKeys+1 end
    end
    local sl=snap and snap.sourceLayer or nil
    local ratios,gaps={}, {}
    local function ratio(name,have,of)
        if of and of>0 then ratios[#ratios+1]={name=name,have=have,of=of,pct=r2(have/of*100)} end
        return of and of>0 and have/of or nil
    end
    local rs={}
    if deepCov and deepCov.remotesInventory and deepCov.remotesInventory>0 then rs[#rs+1]=ratio("remote_called",deepCov.remotesCalled or 0,deepCov.remotesInventory) end
    rs[#rs+1]=ratio("calls_observed",observed,total)
    rs[#rs+1]=ratio("calls_unconfounded",valid,observed)
    rs[#rs+1]=ratio("state_keys_active",activeKeys,nKeys)
    if sl and type(sl.clientScripts)=="number" and sl.clientScripts>0 then rs[#rs+1]=ratio("source_analyzed",sl.analyzed or 0,sl.clientScripts) end
    local function gap(w,code,detail,action) gaps[#gaps+1]={weight=w,code=code,detail=detail,action=action} end
    if deepCov and (deepCov.remotesInventory or 0)>0 and (deepCov.remotesCalled or 0)<deepCov.remotesInventory then
        gap(5,"remotes_uncalled",("%d/%d remote chưa gọi lần nào: %s"):format(deepCov.remotesInventory-(deepCov.remotesCalled or 0),deepCov.remotesInventory,table.concat(cap(deepCov.uncalled or {},5),", ")),"Thực hiện hành động liên quan trong game rồi REC lại.")
    end
    if total>0 and (total-observed)/total>0.2 then
        local parts={}
        for why,n in pairs(skips) do parts[#parts+1]=why.."×"..n end
        table.sort(parts)
        gap(4,"calls_unobserved",("%d/%d lần gọi không quan sát được trạng thái (%s)"):format(total-observed,total,table.concat(parts,", ")),"Giảm tần suất thao tác hoặc tăng khoảng nghỉ giữa các lần gọi cùng remote.")
    end
    if observed>0 and confounded/observed>0.2 then
        gap(4,"calls_confounded",("%d/%d lần gọi bị lần gọi khác chồng lên"):format(confounded,observed),"Gọi từng hành động riêng lẻ, cách nhau vài giây.")
    end
    if sl and ((sl.failed or 0)>0 or (sl.timeouts or 0)>0 or sl.status=="decompile_unavailable" or (sl.truncatedByCap or 0)>0) then
        gap(3,"source_incomplete",("Source: trạng thái %s, lỗi %d, hết giờ %d, bị cắt %d"):format(tostring(sl.status),sl.failed or 0,sl.timeouts or 0,sl.truncatedByCap or 0),"Dùng SRC FULL hoặc xuất source từ Studio được cấp quyền.")
    end
    if nKeys>0 and activeKeys<nKeys then
        gap(2,"state_keys_static",("%d/%d khóa state chưa đổi đủ 3 lần"):format(nKeys-activeKeys,nKeys),"Chơi đủ lâu để các khóa này biến động.")
    end
    if #inconsistent>0 then
        gap(2,"properties_inconsistent",("%d lớp có đối tượng có thuộc tính và đối tượng không (ví dụ %s)"):format(#inconsistent,inconsistent[1].class),"Có thể do lỗi đọc thuộc tính hoặc streaming; quét lại.")
    end
    if (ST and ST.dropped or 0)>0 then gap(2,"state_log_trimmed",("Nhật ký state đã cắt %d mục cũ"):format(ST.dropped),"Chia phiên ghi ngắn hơn.") end
    table.sort(gaps,function(a,b) if a.weight~=b.weight then return a.weight>b.weight end return a.code<b.code end)
    local s,n=0,0
    for _,v in pairs(rs) do if v then s=s+v;n=n+1 end end
    local score=n>0 and s/n or nil
    return {status="OBSERVED_COVERAGE",completeness=score and r2(score) or nil,
        level=score and (score>=0.8 and "HIGH" or (score>=0.5 and "MEDIUM" or "LOW")) or "UNKNOWN",
        objects={total=nObj,propertySlots=slots,byCategory=byCat},ratios=ratios,
        events={total=total,observed=observed,valid=valid,confounded=confounded,skipReasons=skips},
        state={keys=nKeys,active=activeKeys},propertyInconsistency=cap(inconsistent,5),gaps=cap(gaps,8),
        note="Độ phủ tính trên phần client quan sát được; không phải toàn bộ game."}
end

-- Evidence Traceability: moi ket luan -> call / state seq / snapshot goc (co the giai ma lai bang IN.resolve)
local function pickSpread(list,n)
    if #list<=n then local o={} for i,v in ipairs(list) do o[i]=v end return o end
    local o={}
    for i=1,n do o[i]=list[math.max(1,math.ceil(i*#list/n))] end
    return o
end
function IN.trace(mechs,anomalies,calls,ST,sessionId)
    local byRemote,scans={}, {}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.observed==true and c.callIndex then
            local rm=tostring(c.remote)
            local l=byRemote[rm]
            if not l then l={};byRemote[rm]=l end
            l[#l+1]=c
            if c.scanId then scans[tostring(c.scanId)]=true end
        end
    end
    local seqByKey={}
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" and e.k and e.seq then
            local l=seqByKey[e.k]
            if not l then l={};seqByKey[e.k]=l end
            l[#l+1]=e
        end
    end
    local function scanList() local o={} for k in pairs(scans) do o[#o+1]=k end table.sort(o) return cap(o,6) end
    local out={sessionId=sessionId,scans=scanList(),mechanisms={},anomalies={}}
    for _,m in ipairs(mechs or {}) do
        if type(m)=="table" and m.system then
            local idx,clocks,rems={}, {}, {}
            for _,p in ipairs(m.remotes or {}) do
                for _,c in ipairs(byRemote[tostring(p)] or {}) do
                    idx[#idx+1]=c.callIndex;clocks[#clocks+1]=tonumber(c.clock) or 0
                end
                rems[#rems+1]=tostring(p)
            end
            table.sort(idx)
            local seqs={}
            for _,k in ipairs(m.stateKeys or {}) do
                for _,e in ipairs(seqByKey[k] or {}) do seqs[#seqs+1]=e.seq end
            end
            table.sort(seqs)
            if #idx>0 or #seqs>0 then
                table.sort(clocks)
                out.mechanisms[tostring(m.system)]={calls=pickSpread(idx,10),callCount=#idx,stateSeq=pickSpread(seqs,10),stateCount=#seqs,
                    firstClock=clocks[1],lastClock=clocks[#clocks],remotes=cap(rems,6),keys=cap(m.stateKeys or {},6)}
            end
        end
    end
    for i,a in ipairs(anomalies or {}) do
        if i>20 then break end
        local idx,seqs={}, {}
        local clk=tonumber(a.clock)
        for _,c in ipairs(a.remote and byRemote[tostring(a.remote)] or {}) do
            if clk==nil or math.abs((tonumber(c.clock) or 0)-clk)<=0.01 then idx[#idx+1]=c.callIndex end
        end
        if #idx==0 and clk then
            local best,bd
            for _,l in pairs(byRemote) do for _,c in ipairs(l) do
                local d=math.abs((tonumber(c.clock) or 0)-clk)
                if not bd or d<bd then best,bd=c,d end
            end end
            if best and bd<=5 then idx[1]=best.callIndex end
        end
        for _,e in ipairs(a.key and seqByKey[a.key] or {}) do
            if not clk or math.abs((tonumber(e.c) or 0)-clk)<=5 then seqs[#seqs+1]=e.seq end
        end
        if #idx>0 or #seqs>0 then out.anomalies[#out.anomalies+1]={index=i,type=a.type,remote=a.remote,key=a.key,calls=cap(idx,5),stateSeq=cap(seqs,5)} end
    end
    return out
end
function IN.resolve(trace,calls,ST,limit)
    limit=limit or 8
    local want={}
    for _,i in ipairs(trace and trace.calls or {}) do want[i]=true end
    local res={}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and want[c.callIndex] and #res<limit then
            local d={}
            for k,v in pairs(type(c.stateDiff)=="table" and c.stateDiff or {}) do
                if type(v)=="table" and #d<3 then d[#d+1]=tostring(k)..": "..tostring(v.before).."→"..tostring(v.after) end
            end
            table.sort(d)
            res[#res+1]={callIndex=c.callIndex,clock=c.clock,remote=c.remote,args=tostring(c.argsText or ""):sub(1,50),outcome=c.outcome,diff=d,scanId=c.scanId}
        end
    end
    local sw={}
    for _,i in ipairs(trace and trace.stateSeq or {}) do sw[i]=true end
    local sres={}
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" and sw[e.seq] and #sres<limit then sres[#sres+1]={seq=e.seq,clock=e.c,key=e.k,from=e.from,to=e.to} end
    end
    return {calls=res,state=sres}
end

-- Protocol Evolution: chu ky giao tiep tung remote (kieu tra ve, tap ket qua, loai loi, khoa state anh huong, do tre) so giua cac phien
local function shapeOf(v,depth)
    depth=depth or 0
    local t=type(v)
    if t~="table" then return t end
    if depth>=2 then return "table" end
    local ks={}
    for k in pairs(v) do ks[#ks+1]=tostring(k) end
    table.sort(ks)
    local parts={}
    for i,k in ipairs(ks) do
        if i>8 then parts[#parts+1]="…";break end
        parts[#parts+1]=k..":"..shapeOf(v[k]~=nil and v[k] or v[tonumber(k)],depth+1)
    end
    return "{"..table.concat(parts,",").."}"
end
local function errClass(text)
    local low=tostring(text or ""):lower()
    for _,def in ipairs(ERR_CLASSES) do
        for _,w in ipairs(def[2]) do if low:find(w,1,true) then return def[1] end end
    end
    return "other"
end
local function setStr(t)
    local l={}
    for k in pairs(t) do l[#l+1]=k end
    table.sort(l)
    return table.concat(l,",")
end
function IN.protocol(ledger,sid,ver,calls)
    if type(ledger)~="table" then return {status="UNAVAILABLE",reason="no_ledger"} end
    local by={}
    for _,c in ipairs(sortedObserved(calls)) do
        local rm=tostring(c.remote)
        local x=by[rm]
        if not x then x={n=0,cls=c.className,ret={},outcomes={},err={},keys={},lat={}};by[rm]=x end
        x.n=x.n+1
        if c.ret~=nil then x.ret[shapeOf(c.ret)]=true end
        x.outcomes[c.outcome or "unknown"]=true
        for _,n in ipairs(type(c.notices)=="table" and c.notices or {}) do
            if type(n)=="table" and n.kind=="failure" then x.err[errClass(n.text)]=true end
        end
        if type(c.stateDiff)=="table" then for k in pairs(c.stateDiff) do x.keys[tostring(k)]=true end end
        if type(c.latency)=="number" then x.lat[#x.lat+1]=c.latency end
    end
    local cur={}
    local names={}
    for rm in pairs(by) do names[#names+1]=rm end
    table.sort(names)
    for i,rm in ipairs(names) do
        if i>150 then break end
        local x=by[rm]
        local med=#x.lat>0 and median(x.lat) or nil
        cur[rm]={n=x.n,cls=x.cls,ret=setStr(x.ret):sub(1,120),outcomes=setStr(x.outcomes),err=setStr(x.err),keys=setStr(x.keys):sub(1,120),
            lat=med and (med<0.3 and "fast" or (med<1 and "mid" or "slow")) or nil}
    end
    local oc=ledger.protoCur
    if type(oc)=="table" and oc.sid~=sid then ledger.protoPrev=oc end
    ledger.protoCur={sid=sid,ver=ver,remotes=cur}
    local pv=ledger.protoPrev
    if type(pv)~="table" or type(pv.remotes)~="table" then
        return {status="BASELINE",remotes=#names,note="Phiên đầu tiên: đã lưu chữ ký giao tiếp làm mốc."}
    end
    local events,newR,goneR={}, {}, {}
    for rm,c in pairs(cur) do
        local p=pv.remotes[rm]
        if not p then newR[#newR+1]=rm
        elseif c.n>=3 and p.n>=3 then
            for _,f in ipairs({"cls","ret","outcomes","err","keys","lat"}) do
                if c[f]~=p[f] and not (c[f]==nil and p[f]==nil) then
                    events[#events+1]={remote=rm,field=f,before=p[f] or "∅",after=c[f] or "∅"}
                end
            end
        end
    end
    for rm,p in pairs(pv.remotes) do if not cur[rm] and p.n>=3 then goneR[#goneR+1]=rm end end
    table.sort(newR);table.sort(goneR)
    table.sort(events,function(a,b) if a.remote~=b.remote then return a.remote<b.remote end return a.field<b.field end)
    local same=(pv.ver==ver)
    return {status="OBSERVED_DIFF",previousSession=pv.sid,previousVersion=pv.ver,versionChanged=(pv.ver~=nil and ver~=nil and pv.ver~=ver) or nil,
        newRemotes=cap(newR,8),notObservedNow=cap(goneR,8),changes=cap(events,12),changeTotal=#events,
        note=(same and "Cùng phiên bản game: khác biệt có thể do cách chơi khác nhau, chưa chắc giao thức đổi. " or "Khác phiên bản game: khác biệt là ứng viên thay đổi giao thức (cần xác nhận). ").."Chỉ so remote có ≥3 lần quan sát ở cả hai phiên; 'notObservedNow' không có nghĩa remote bị xóa. Chữ ký tham số nằm ở Deep.regression."}
end

-- Causal Validation: so ty le thay doi sau su kien voi cua so doi chung khong co su kien + kiem dinh hoan vi (hat giong co dinh).
-- Day la doi chung quan sat tren du lieu da ghi, KHONG phai can thiep; can thiep that chi lam trong Studio duoc cap quyen (xem plan).
local function countIn(ts,a,b)
    -- so phan tu cua ts (da sap xep) trong (a,b]
    local lo,hi=1,#ts+1
    while lo<hi do local m=(lo+hi)//2 if ts[m]>a then hi=m else lo=m+1 end end
    local first=lo
    lo,hi=first,#ts+1
    while lo<hi do local m=(lo+hi)//2 if ts[m]>b then hi=m else lo=m+1 end end
    return lo-first
end
function IN.causal(calls,ST,per,opts)
    opts=opts or {}
    local obs={}
    for _,c in ipairs(sortedObserved(calls)) do if not c.concurrentCalls then obs[#obs+1]=c end end
    local W=opts.window
    if not W then
        local ws={}
        for _,c in ipairs(obs) do if type(c.window)=="number" then ws[#ws+1]=c.window end end
        W=#ws>0 and median(ws) or 2.0
    end
    local KT,t0,t1={}, math.huge,-math.huge
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" and e.k and not e.ui and type(e.c)=="number" then
            local l=KT[e.k]
            if not l then l={};KT[e.k]=l end
            l[#l+1]=e.c
            if e.c<t0 then t0=e.c end
            if e.c>t1 then t1=e.c end
        end
    end
    for _,c in ipairs(obs) do
        local t=ck(c)
        if t<t0 then t0=t end
        if t>t1 then t1=t end
    end
    for _,l in pairs(KT) do table.sort(l) end
    local periodicKey={}
    for _,p in ipairs(per and per.periodicKeys or {}) do if p.unattributedShare>=0.6 then periodicKey[p.key]=true end end
    local byRemote,order={}, {}
    for _,c in ipairs(obs) do
        local rm=tostring(c.remote)
        local x=byRemote[rm]
        if not x then x={times={},keyCount={}};byRemote[rm]=x;order[#order+1]=rm end
        x.times[#x.times+1]=ck(c)
        if type(c.stateDiff)=="table" then for k in pairs(c.stateDiff) do x.keyCount[k]=(x.keyCount[k] or 0)+1 end end
    end
    table.sort(order)
    local T=t1-t0
    local results,plan={}, {}
    local function lcg(seed) local s=seed return function() s=(s*1103515245+12345)%2147483648 return s/2147483648 end end
    for _,rm in ipairs(order) do
        local x=byRemote[rm]
        if #x.times>=6 and T>4*W then
            local keys={}
            for k,n in pairs(x.keyCount) do if n>=3 and KT[k] then keys[#keys+1]=k end end
            table.sort(keys)
            for _,k in ipairs(keys) do
                if #results>=12 then break end
                local ts=KT[k]
                local hits=0
                for _,t in ipairs(x.times) do if countIn(ts,t,t+W)>0 then hits=hits+1 end end
                local hitRate=hits/#x.times
                -- cua so doi chung: khong co su kien cua remote nay trong (t-W, t+W)
                local ctl,ctlHit=0,0
                local t=t0
                while t+W<=t1 do
                    local clean=true
                    for _,e in ipairs(x.times) do if e>t-W and e<t+W then clean=false;break end end
                    if clean then ctl=ctl+1;if countIn(ts,t,t+W)>0 then ctlHit=ctlHit+1 end end
                    t=t+W/2
                end
                local ctlRate=ctl>0 and ctlHit/ctl or nil
                -- hoan vi: dich vong nhat ky thay doi cua khoa
                local rnd=lcg(12345+#k)
                local ge,B=0,200
                for _=1,B do
                    local off=W+rnd()*math.max(T-2*W,0)
                    local sh={}
                    for i,v in ipairs(ts) do sh[i]=t0+((v-t0+off)%T) end
                    table.sort(sh)
                    local h=0
                    for _,e in ipairs(x.times) do if countIn(sh,e,e+W)>0 then h=h+1 end end
                    if h/#x.times>=hitRate then ge=ge+1 end
                end
                local p=(ge+1)/(B+1)
                local lift=ctlRate and (hitRate/math.max(ctlRate,1/(2*math.max(ctl,1)))) or nil
                local verdict
                if ctl<8 then verdict="insufficient_controls"
                elseif p<=0.05 and hitRate>=0.5 and lift and lift>=2 then verdict="associated_beyond_background"
                elseif p>0.2 then verdict="indistinguishable_from_background"
                else verdict="weak_association" end
                local r={remote=rm,key=k,events=#x.times,window=r2(W),hitRate=r2(hitRate),controlRate=ctlRate and r2(ctlRate) or nil,controlWindows=ctl,
                    lift=lift and r2(lift) or nil,permutationP=r2(p),verdict=verdict,periodicKeyConfound=periodicKey[k] or nil}
                results[#results+1]=r
                if verdict~="associated_beyond_background" or periodicKey[k] then
                    plan[#plan+1]={remote=rm,key=k,reason=periodicKey[k] and "Khóa đổi theo chu kỳ nền, khó tách" or verdict}
                end
            end
        end
    end
    table.sort(results,function(a,b) if a.verdict~=b.verdict then return a.verdict<b.verdict end if a.permutationP~=b.permutationP then return a.permutationP<b.permutationP end return a.remote..a.key<b.remote..b.key end)
    return {status="CONTROL_WINDOW_TEST",window=r2(W),results=cap(results,12),
        interventionPlan=#plan>0 and {pairs=cap(plan,6),design={
            "Chỉ làm trong Studio được cấp quyền, trên bản sao game có thể chạy lại.",
            "Với mỗi cặp: thực hiện ≥10 lần hành động xen kẽ ngẫu nhiên với ≥10 khoảng im lặng cùng độ dài, cách nhau ≥3 lần cửa sổ.",
            "Ghi lại bằng REC rồi chạy lại phân tích; chỉ khi khác biệt vẫn có sau khi đã ngẫu nhiên hóa thứ tự mới có cơ sở nói hành động tạo ra thay đổi."}} or nil,
        note="Đối chứng quan sát trên dữ liệu đã ghi; không phải can thiệp. 'associated_beyond_background' nghĩa là thay đổi xuất hiện sau hành động nhiều hơn mức nền, chưa chứng minh nhân quả (có thể do khóa đổi theo chu kỳ hoặc hành động khác đi kèm)."}
end

-- Offline Replay & Regression: chay lai cac bo phan tich tren du lieu da ghi, so voi ket qua da luu cho cung bo du lieu
RUM.Replay=(function()
local R={VERSION="1.0",GOLDEN_MAX=5}
R.ANALYZERS={
    {name="anomalies",version="1.0",fn=function(ds) local o={} for _,a in ipairs(IN.anomalies(ds.calls,ds.ST,nil)) do o[#o+1]=a.type.."|"..tostring(a.remote).."|"..tostring(a.key) end return o end},
    {name="comm",version="1.0",fn=function(ds) local o={} for _,x in ipairs(IN.comm(ds.calls).items) do for _,f in ipairs(x.flags) do o[#o+1]=x.remote.."|"..f end end return o end},
    {name="periodic",version="1.0",fn=function(ds) local r=IN.periodic(ds.ST,ds.calls) local o={} for _,x in ipairs(r.periodicKeys) do o[#o+1]="key|"..x.key end for _,x in ipairs(r.timeGated) do o[#o+1]="gate|"..x.remote.."|"..x.key end return o end},
    {name="correlate",version="1.0",fn=function(ds) local o={} for _,x in ipairs(IN.correlate(ds.calls).links) do o[#o+1]=x.remote.."|"..x.key end return o end},
    {name="errors",version="1.0",fn=function(ds) local o={} for _,x in ipairs(IN.errors(ds.calls).items) do o[#o+1]=x.class.."|"..x.remote end return o end},
    {name="integrity",version="1.0",fn=function(ds) local o={} for _,x in ipairs(IN.integrity(ds.calls,4).issues) do o[#o+1]=x.type end return o end},
    {name="causal",version="1.0",fn=function(ds) local o={} for _,x in ipairs(IN.causal(ds.calls,ds.ST,nil).results) do o[#o+1]=x.remote.."|"..x.key.."|"..x.verdict end return o end},
}
function R.dataset(calls,ST)
    local parts,n={}, 0
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.observed==true then
            n=n+1
            if n<=4000 then parts[#parts+1]=tostring(c.callIndex)..":"..tostring(c.remote)..":"..tostring(c.outcome)..":"..tostring(c.clock) end
        end
    end
    local sp={}
    for i,e in ipairs(ST and ST.log or {}) do
        if i>4000 then break end
        sp[#sp+1]=tostring(e.seq)..":"..tostring(e.k)..":"..tostring(e.to)
    end
    table.sort(parts)
    return {hash=tostring(h31(table.concat(parts,"|").."#"..table.concat(sp,"|"))),calls=n,stateEvents=#(ST and ST.log or {})}
end
function R.run(ds,analyzers)
    local out={dataset=R.dataset(ds.calls,ds.ST),results={}}
    for _,a in ipairs(analyzers or R.ANALYZERS) do
        local t0=os.clock()
        local ok,keys=pcall(a.fn,ds)
        if ok and type(keys)=="table" then
            table.sort(keys)
            local seen,u={}, {}
            for _,k in ipairs(keys) do if not seen[k] then seen[k]=true;if #u<80 then u[#u+1]=k end end end
            out.results[a.name]={version=a.version,keys=u,count=#keys,ms=math.floor((os.clock()-t0)*1e5+0.5)/100}
        else
            out.results[a.name]={version=a.version,error=tostring(keys):sub(1,80)}
        end
    end
    return out
end
-- so sanh hai ket qua (hoac hai thuat toan tren cung du lieu): them / mat theo tung bo phan tich
function R.compare(a,b)
    local changes={}
    local names={}
    for n in pairs(a.results) do names[n]=true end
    for n in pairs(b.results) do names[n]=true end
    local list={}
    for n in pairs(names) do list[#list+1]=n end
    table.sort(list)
    for _,n in ipairs(list) do
        local x,y=a.results[n],b.results[n]
        if x and y and x.keys and y.keys then
            local sx,sy={}, {}
            for _,k in ipairs(x.keys) do sx[k]=true end
            for _,k in ipairs(y.keys) do sy[k]=true end
            local added,removed={}, {}
            for _,k in ipairs(y.keys) do if not sx[k] then added[#added+1]=k end end
            for _,k in ipairs(x.keys) do if not sy[k] then removed[#removed+1]=k end end
            if #added>0 or #removed>0 or x.version~=y.version then
                changes[#changes+1]={analyzer=n,versionBefore=x.version,versionAfter=y.version,added=cap(added,6),removed=cap(removed,6),addedTotal=#added,removedTotal=#removed,
                    versionChanged=x.version~=y.version or nil}
            end
        end
    end
    return changes
end
-- doi chieu thuat toan cu/moi (hai ham) tren cung du lieu da ghi
function R.diffAlgorithms(ds,oldFn,newFn)
    local function wrap(fn) return {{name="algo",version="x",fn=fn}} end
    local a=R.run(ds,wrap(oldFn))
    local b=R.run(ds,wrap(newFn))
    return R.compare(a,b)
end
function R.check(ledger,ds)
    local cur=R.run(ds)
    if type(ledger)~="table" then return {status="UNAVAILABLE",dataset=cur.dataset} end
    ledger.replay=ledger.replay or {golden={},order={}}
    local rp=ledger.replay
    local g=rp.golden[cur.dataset.hash]
    local res={status="BASELINE",dataset=cur.dataset,analyzers=0}
    for _ in pairs(cur.results) do res.analyzers=res.analyzers+1 end
    if g then
        local changes=R.compare(g,cur)
        res.status=#changes>0 and "BEHAVIOR_CHANGED" or "IDENTICAL"
        res.changes=cap(changes,8)
        res.note=#changes>0 and "Cùng bộ dữ liệu đã ghi nhưng kết quả khác lần trước: do nâng phiên bản thuật toán hoặc thay đổi hành vi. Xem 'changes' để biết thêm/mất gì." or "Cùng bộ dữ liệu, kết quả giống hệt lần trước."
    else
        res.note="Bộ dữ liệu mới: đã lưu kết quả hiện tại làm mốc để so lần phân tích lại sau."
    end
    if not g or res.status~="IDENTICAL" then
        if not rp.golden[cur.dataset.hash] then rp.order[#rp.order+1]=cur.dataset.hash end
        rp.golden[cur.dataset.hash]=cur
        while #rp.order>R.GOLDEN_MAX do local old=table.remove(rp.order,1);rp.golden[old]=nil end
    end
    return res
end
RUM.Tests.add("replay: cung du lieu -> giong het; doi thuat toan -> co them/mat; du lieu moi -> mot moc moi",function()
    local calls={}
    for i=1,10 do calls[#calls+1]={remote="G.Buy",observed=true,callIndex=i,clock=i,outcome="state_changed",stateDiff={Coins={before=100,after=90-(i==7 and 500 or 0)}},preState={Coins=100}} end
    local ds={calls=calls,ST={log={}}}
    local L={}
    local a=R.check(L,ds)
    if a.status~="BASELINE" then return false,"mac dinh "..tostring(a.status) end
    if R.check(L,ds).status~="IDENTICAL" then return false,"giong het" end
    local d=R.diffAlgorithms(ds,function() return {"a","b"} end,function() return {"b","c"} end)
    if #d~=1 or d[1].added[1]~="c" or d[1].removed[1]~="a" then return false,"so sanh thuat toan" end
    -- doi thuat toan that trong ANALYZERS (mo phong nang phien ban)
    local orig=R.ANALYZERS[1].fn
    R.ANALYZERS[1].fn=function() return {"gia|x|y"} end
    R.ANALYZERS[1].version="2.0"
    local c=R.check(L,ds)
    R.ANALYZERS[1].fn=orig;R.ANALYZERS[1].version="1.0"
    if c.status~="BEHAVIOR_CHANGED" or c.changes[1].analyzer~="anomalies" or not c.changes[1].versionChanged then return false,"doi hanh vi" end
    local ds2={calls={calls[1]},ST={log={}}}
    return R.check(L,ds2).status=="BASELINE","du lieu moi"
end)
return R
end)()

RUM.Tests.add("intel.coverage: do phu theo muc + khoang trong uu tien",function()
    local db={objects={
        a={rec={className="Part",category="Other",properties={Size=1}}},
        b={rec={className="Part",category="Other"}},
        c={rec={className="Folder",category="Other"}}}}
    local calls={{observed=true,remote="G.A"},{observed=true,remote="G.A",concurrentCalls=1},{outcome="not_observed",skipReason="min_gap_per_remote"},{outcome="not_observed",skipReason="min_gap_per_remote"}}
    local ST={keys={Coins={changes=5},Gems={changes=1}},dropped=3,log={}}
    local r=IN.coverage(db,calls,ST,{sourceLayer={status="done",clientScripts=10,analyzed=7,failed=2,timeouts=0}},{remotesInventory=4,remotesCalled=1,uncalled={"B","C","D"}})
    if r.objects.total~=3 or r.propertyInconsistency[1].class~="Part" then return false,"doi tuong" end
    if r.events.total~=4 or r.events.observed~=2 or r.events.confounded~=1 or r.events.skipReasons.min_gap_per_remote~=2 then return false,"su kien" end
    if r.gaps[1].code~="remotes_uncalled" then return false,"uu tien "..tostring(r.gaps[1].code) end
    local has={} for _,g in ipairs(r.gaps) do has[g.code]=true end
    if not (has.calls_unobserved and has.source_incomplete and has.state_keys_static and has.state_log_trimmed) then return false,"khoang trong" end
    return r.level=="LOW" or r.level=="MEDIUM","muc "..tostring(r.level)
end)
RUM.Tests.add("intel.truy vet: co che/bat thuong -> call + state seq; giai ma lai duoc",function()
    local calls={}
    for i=1,14 do calls[#calls+1]={callIndex=i,scanId="S1-001",remote="G.Buy",observed=true,clock=i,outcome="state_changed",argsText="x"..i,stateDiff={Coins={before=i,after=i-1}}} end
    local ST={log={}}
    for i=1,14 do ST.log[#ST.log+1]={seq=100+i,c=i,k="Coins",from=i,to=i-1} end
    local t=IN.trace({{system="Shop",remotes={"G.Buy"},stateKeys={"Coins"}},{system="Ghost",remotes={"G.None"},stateKeys={}}},{{type="negative_balance",remote="G.Buy",key="Coins",clock=5}},calls,ST,"S1")
    local m=t.mechanisms.Shop
    if not m or m.callCount~=14 or #m.calls~=10 or m.stateCount~=14 or t.mechanisms.Ghost then return false,"co che" end
    if t.scans[1]~="S1-001" then return false,"snapshot" end
    local a=t.anomalies[1]
    if not a or a.calls[1]~=5 or a.stateSeq[1]==nil then return false,"bat thuong" end
    local r=IN.resolve(m,calls,ST,4)
    return #r.calls==4 and r.calls[1].callIndex==m.calls[1] and #r.state==4 and r.state[1].key=="Coins","giai ma"
end)
RUM.Tests.add("intel.tien hoa giao thuc: doi kieu tra ve / tap ket qua / loai loi / khoa anh huong giua phien",function()
    local function mk(ret,outc,txt,key)
        local c={}
        for i=1,4 do c[#c+1]={remote="G.Buy",observed=true,clock=i,className="RemoteFunction",ret=ret,outcome=outc,latency=0.1,notices=txt and {{kind="failure",text=txt}} or {},stateDiff={[key]={before=1,after=2}}} end
        return c
    end
    local L={}
    if IN.protocol(L,"S1",1,mk({argc=1,values={["1"]=true}},"state_changed",nil,"Coins")).status~="BASELINE" then return false,"mot" end
    local r=IN.protocol(L,"S2",2,mk({argc=2,values={["1"]=true,["2"]="x"}},"failure_message","Not enough coins","Gems"))
    if r.status~="OBSERVED_DIFF" or not r.versionChanged then return false,"diff" end
    local f={} for _,c in ipairs(r.changes) do f[c.field]=true end
    if not (f.ret and f.outcomes and f.err and f.keys) then return false,"truong" end
    local r2=IN.protocol(L,"S2",2,mk({argc=2,values={["1"]=true,["2"]="x"}},"failure_message","Not enough coins","Gems"))
    return r2.previousSession=="S1" and r2.changeTotal==r.changeTotal,"cung phien khong cong don"
end)
RUM.Tests.add("intel.nhan qua: hanh dong tao thay doi vuot nen -> associated; khoa nen ngau nhien -> indistinguishable",function()
    local calls,ST={}, {log={}}
    -- hanh dong o t=10,30,..: khoa Coins doi ngay sau 0.5s; Noise doi deu 7s doc theo thoi gian khong lien quan
    for i=1,12 do
        local t=i*20
        calls[#calls+1]={remote="G.Buy",observed=true,clock=t,outcome="state_changed",window=2,stateDiff={Coins={before=1,after=2}}}
        ST.log[#ST.log+1]={seq=#ST.log+1,c=t+0.5,k="Coins",from=1,to=2}
    end
    for i=1,12 do
        calls[#calls+1]={remote="G.Ping",observed=true,clock=i*20+3.3,outcome="state_changed",window=2,stateDiff={Noise={before=1,after=2}}}
    end
    local tt=0
    while tt<260 do tt=tt+1.9;ST.log[#ST.log+1]={seq=#ST.log+1,c=tt,k="Noise",from=1,to=2} end
    local r=IN.causal(calls,ST,nil)
    local by={} for _,x in ipairs(r.results) do by[x.remote.."|"..x.key]=x end
    local a=by["G.Buy|Coins"]
    if not a or a.verdict~="associated_beyond_background" or a.controlWindows<8 then return false,"association "..tostring(a and a.verdict) end
    local b=by["G.Ping|Noise"]
    if not b or b.verdict=="associated_beyond_background" then return false,"nen "..tostring(b and b.verdict) end
    return r.interventionPlan~=nil and #r.interventionPlan.design>=3,"ke hoach can thiep"
end)

-- ---------- 12) Data Reliability / Explorer Pro / Remote Inspector Pro / Evidence Graph (V10.9) ----------
-- Data Reliability: do tin cay TUNG lan goi + tim thay doi state khong thuoc lan goi nao (co the bi bo sot) + goi y cua so.
-- Chi doc calls/ST da thu; khong thu thap lai. Day la danh gia du lieu client da quan sat, khong phai do dung so voi server.
function IN.reliability(calls,ST,opts)
    opts=opts or {}
    local win=tonumber(opts.window) or 4
    local obs=sortedObserved(calls)
    local n=#obs
    if n==0 then return {status="NO_DATA",calls=0,notes={"Chưa có lần gọi nào được quan sát đầy đủ."}} end
    local reasons,per,gr={}, {}, {reliable=0,qualified=0,unreliable=0}
    local settles,dupes={}, 0
    local seenAt={}
    local intervals={}
    local function bump(code) reasons[code]=(reasons[code] or 0)+1 end
    for _,c in ipairs(obs) do
        local rs,hard={}, false
        if c.concurrentCalls then rs[#rs+1]="concurrent";hard=true end
        if type(c.preState)~="table" then rs[#rs+1]="no_pre_state";hard=true end
        if type(c.stateDiff)~="table" then rs[#rs+1]="no_diff";hard=true end
        if c.preStateTruncated then rs[#rs+1]="pre_state_truncated" end
        if c.settleOpen then rs[#rs+1]="window_still_changing" end
        if c.outcome==nil then rs[#rs+1]="no_outcome" end
        local w=tonumber(c.window) or win
        if type(c.latency)=="number" and c.latency>=w*0.8 then rs[#rs+1]="latency_near_window_end" end
        if type(c.settle)=="number" then settles[#settles+1]=c.settle end
        local dk=tostring(c.remote).."|"..tostring(c.argsText or "")
        local prev=seenAt[dk]
        if prev and math.abs(ck(c)-prev)<0.05 then rs[#rs+1]="duplicate_suspect";dupes=dupes+1 end
        seenAt[dk]=ck(c)
        for _,code in ipairs(rs) do bump(code) end
        local g=hard and "unreliable" or (#rs>0 and "qualified" or "reliable")
        gr[g]=gr[g]+1
        local rm=tostring(c.remote)
        local p=per[rm]
        if not p then p={remote=rm,calls=0,reliable=0,qualified=0,unreliable=0,codes={}};per[rm]=p end
        p.calls=p.calls+1;p[g]=p[g]+1
        for _,code in ipairs(rs) do p.codes[code]=(p.codes[code] or 0)+1 end
        intervals[#intervals+1]={ck(c),ck(c)+math.max(w,tonumber(c.settle) or 0)}
    end
    -- thay doi state nam ngoai moi cua so lan goi (co the do nguon chua quan sat: server tick, remote chua hook, UI)
    table.sort(intervals,function(a,b) return a[1]<b[1] end)
    local merged={}
    for _,iv in ipairs(intervals) do
        local last=merged[#merged]
        if last and iv[1]<=last[2] then if iv[2]>last[2] then last[2]=iv[2] end else merged[#merged+1]={iv[1],iv[2]} end
    end
    local ev={}
    for _,e in ipairs(ST and ST.log or {}) do if type(e)=="table" and e.k and not e.ui then ev[#ev+1]=e end end
    table.sort(ev,function(a,b) return (tonumber(a.c) or 0)<(tonumber(b.c) or 0) end)
    local un,byKey,mi=0,{},1
    for _,e in ipairs(ev) do
        local t=tonumber(e.c) or 0
        while merged[mi] and merged[mi][2]<t do mi=mi+1 end
        local inside=merged[mi] and merged[mi][1]<=t
        local x=byKey[e.k]
        if not x then x={key=e.k,total=0,unattributed=0};byKey[e.k]=x end
        x.total=x.total+1
        if not inside then x.unattributed=x.unattributed+1;un=un+1 end
    end
    local keys={}
    for _,x in pairs(byKey) do if x.unattributed>0 then x.share=r2(x.unattributed/x.total);keys[#keys+1]=x end end
    table.sort(keys,function(a,b) if a.unattributed~=b.unattributed then return a.unattributed>b.unattributed end return a.key<b.key end)
    local missed={total=#ev,unattributed=un,share=#ev>0 and r2(un/#ev) or 0,keys=cap(keys,6)}
    local list={}
    for _,p in pairs(per) do p.score=r2((p.reliable+0.5*p.qualified)/p.calls);list[#list+1]=p end
    table.sort(list,function(a,b) if a.score~=b.score then return a.score<b.score end return a.remote<b.remote end)
    local score=r2((gr.reliable+0.5*gr.qualified)/n)
    if #ev>0 then score=r2(score*(1-0.5*missed.share)) end
    local actions={}
    local openShare=(reasons.window_still_changing or 0)/n
    if openShare>0.1 and #settles>0 then
        table.sort(settles)
        local p90=settles[math.max(1,math.ceil(#settles*0.9))]
        actions[#actions+1]={code="extend_window",detail=("%d%% lần gọi còn đổi state khi cửa sổ đóng: thử cửa sổ ≥ %ss (p90 thời gian ổn định = %ss)."):format(math.floor(openShare*100),tostring(r2(p90+0.5)),tostring(r2(p90)))}
    end
    if (reasons.concurrent or 0)/n>0.1 then actions[#actions+1]={code="isolate_calls",detail="Nhiều lần gọi chồng nhau: thực hiện từng hành động riêng khi REC để tách tác động."} end
    if missed.share>0.3 and missed.total>=5 then actions[#actions+1]={code="unattributed_state",detail=("%d%% thay đổi state không nằm trong cửa sổ của lần gọi nào (khóa nhiều nhất: %s): có thể còn nguồn chưa quan sát."):format(math.floor(missed.share*100),keys[1] and keys[1].key or "?")} end
    if dupes>0 then actions[#actions+1]={code="duplicates",detail=("%d lần gọi nghi trùng lặp (cùng remote+tham số trong <0.05s): có thể đếm đôi."):format(dupes)} end
    return {status="OBSERVED_DATA_CHECK",calls=n,grades=gr,reasons=reasons,score=score,level=score>=0.85 and "HIGH" or (score>=0.6 and "MEDIUM" or "LOW"),
        missedStateChanges=missed,duplicateSuspects=dupes,worstRemotes=cap(list,5),actions=actions,
        note="Điểm phản ánh độ tin cậy của dữ liệu client đã thu (khóa ngoài cửa sổ có thể do nguồn không quan sát được), không phải độ đúng so với server."}
end

-- Explorer Pro: chi muc cay (xay 1 lan), duyet con theo duong dan, xem thuoc tinh + lich su, tim kiem co bo loc.
function IN.explorerIndex(objects,maxObjects)
    maxObjects=maxObjects or 30000
    local kids,n,truncated={}, 0,false
    for key,o in pairs(objects or {}) do
        if type(o)=="table" then
            n=n+1
            if n>maxObjects then truncated=true;break end
            local parts=splitPath(key)
            for i=1,#parts do
                local parent=i==1 and "" or table.concat(parts,".",1,i-1)
                local set=kids[parent]
                if not set then set={};kids[parent]=set end
                set[parts[i]]=true
            end
        end
    end
    return {kids=kids,sorted={},objects=n,truncated=truncated}
end
function IN.exChildren(idx,objects,path,limit)
    path=path or ""
    limit=limit or 30
    local set=idx and idx.kids[path]
    if not set then return {} end
    local names=idx.sorted[path]
    if not names then
        names={}
        for nm in pairs(set) do names[#names+1]=nm end
        table.sort(names)
        idx.sorted[path]=names
    end
    local out={}
    for i=1,math.min(limit,#names) do
        local nm=names[i]
        local p=path=="" and nm or (path.."."..nm)
        local o=objects and objects[p]
        local rec=type(o)=="table" and type(o.rec)=="table" and o.rec or nil
        local sub=0
        if idx.kids[p] then for _ in pairs(idx.kids[p]) do sub=sub+1 end end
        out[#out+1]={name=nm,path=p,class=rec and rec.className or nil,children=sub,changes=type(o)=="table" and o.changes or 0,exists=o~=nil}
    end
    return out,#names
end
function IN.exObject(objects,key,histLimit)
    local o=objects and objects[key]
    if type(o)~="table" then return nil end
    local rec=type(o.rec)=="table" and o.rec or {}
    local props={}
    if type(rec.properties)=="table" then
        local ks={}
        for k in pairs(rec.properties) do ks[#ks+1]=k end
        table.sort(ks)
        for i,k in ipairs(ks) do if i<=40 then props[#props+1]={name=k,value=brief(rec.properties[k])} end end
    end
    local attrs={}
    if type(rec.attributes)=="table" then
        local ks={}
        for k in pairs(rec.attributes) do ks[#ks+1]=tostring(k) end
        table.sort(ks)
        for i,k in ipairs(ks) do if i<=12 then attrs[#attrs+1]={name=k,value=brief(rec.attributes[k])} end end
    end
    local hist={}
    local log=type(o.log)=="table" and o.log or {}
    for i=math.max(1,#log-(histLimit or 12)+1),#log do
        local e=log[i]
        if type(e)=="table" then
            local fs={}
            for j,f in ipairs(type(e.fields)=="table" and e.fields or {}) do
                if j<=4 and type(f)=="table" then fs[#fs+1]={field=tostring(f.field),before=brief(f.before),after=brief(f.after)} end
            end
            hist[#hist+1]={scan=e.scan,fields=fs,fieldCount=type(e.fields)=="table" and #e.fields or 0}
        end
    end
    local tags={}
    if type(rec.tags)=="table" then for i,t in ipairs(rec.tags) do if i<=8 then tags[#tags+1]=tostring(t) end end end
    return {key=key,class=rec.className,category=rec.category,present=o.present,appearances=o.appearances,disappearances=o.disappearances or 0,changes=o.changes or 0,
        properties=props,propertyTotal=type(rec.properties)=="table" and (function() local c=0 for _ in pairs(rec.properties) do c=c+1 end return c end)() or 0,
        attributes=attrs,tags=tags,history=hist,historyTotal=#log}
end
-- tim kiem co bo loc: class:X cat:X prop:Ten val:X changed ; tu khac = khop duong dan/lop/loai
function IN.searchPro(objects,query,limit)
    limit=limit or 20
    local f={text={}, class=nil, cat=nil, prop=nil, val=nil, changed=false}
    for tok in tostring(query or ""):lower():gmatch("%S+") do
        local k,v=tok:match("^(%a+):(.+)$")
        if k=="class" then f.class=v elseif k=="cat" then f.cat=v elseif k=="prop" then f.prop=v elseif k=="val" then f.val=v
        elseif tok=="changed" then f.changed=true else f.text[#f.text+1]=tok end
    end
    if #f.text==0 and not (f.class or f.cat or f.prop or f.val or f.changed) then return {},0 end
    local keys={}
    for k in pairs(objects or {}) do keys[#keys+1]=k end
    table.sort(keys)
    local out,total={}, 0
    for _,k in ipairs(keys) do
        local o=objects[k]
        if type(o)=="table" then
            local rec=type(o.rec)=="table" and o.rec or {}
            local cls=tostring(rec.className or ""):lower()
            local ok=true
            if f.class and not cls:find(f.class,1,true) then ok=false end
            if ok and f.cat and not tostring(rec.category or ""):lower():find(f.cat,1,true) then ok=false end
            if ok and f.changed and (o.changes or 0)<=0 then ok=false end
            local hit
            if ok and (f.prop or f.val) then
                ok=false
                for pn,pv in pairs(type(rec.properties)=="table" and rec.properties or {}) do
                    local nameOk=(not f.prop) or tostring(pn):lower():find(f.prop,1,true)
                    local valOk=(not f.val) or tostring(type(pv)=="table" and ser(pv) or pv):lower():find(f.val,1,true)
                    if nameOk and valOk then ok=true;hit=tostring(pn).."="..brief(pv);break end
                end
            end
            if ok and #f.text>0 then
                local hay=(tostring(k).." "..cls):lower()
                for _,t in ipairs(f.text) do if not hay:find(t,1,true) then ok=false;break end end
            end
            if ok then
                total=total+1
                if #out<limit then out[#out+1]={key=k,class=rec.className,category=rec.category,changes=o.changes or 0,match=hit} end
            end
        end
    end
    return out,total
end

-- Remote Inspector Pro: tham so, ket qua tra ve, ket qua theo tham so, do tre, loi va lich su chi tiet cho tung remote
function IN.remoteInspector(calls,ST,opts)
    opts=opts or {}
    local maxRemotes,perRemote=opts.maxRemotes or 12,opts.perRemote or 40
    local by,order={}, {}
    for _,c in ipairs(sortedObserved(calls)) do
        local rm=tostring(c.remote)
        local l=by[rm]
        if not l then l={};by[rm]=l;order[#order+1]=rm end
        l[#l+1]=c
    end
    table.sort(order,function(a,b) if #by[a]~=#by[b] then return #by[a]>#by[b] end return a<b end)
    local function shapeOf(v)
        local t=type(v)
        if t=="table" then
            if v._t then return tostring(v._t) end
            if v.argc~=nil then return "args" end
            return "table"
        end
        return t
    end
    local out={}
    for i=1,math.min(maxRemotes,#order) do
        local rm=order[i]
        local l=by[rm]
        local params,rets,outcomes,errs,lat,argOut={}, {}, {}, {}, {}, {}
        local keyHits={}
        for _,c in ipairs(l) do
            outcomes[tostring(c.outcome)]=(outcomes[tostring(c.outcome)] or 0)+1
            if type(c.latency)=="number" then lat[#lat+1]=c.latency end
            local vals=type(c.args)=="table" and type(c.args.values)=="table" and c.args.values or nil
            if vals then
                for pos,v in pairs(vals) do
                    local pk=tostring(pos)
                    local p=params[pk]
                    if not p then p={pos=tonumber(pk) or 0,types={},distinct={},nd=0,min=nil,max=nil};params[pk]=p end
                    local t=shapeOf(v)
                    p.types[t]=(p.types[t] or 0)+1
                    local dv=tostring(type(v)=="table" and (v.value or v._t or "table") or v)
                    if not p.distinct[dv] and p.nd<30 then p.distinct[dv]=true;p.nd=p.nd+1 end
                    if type(v)=="number" then
                        if not p.min or v<p.min then p.min=v end
                        if not p.max or v>p.max then p.max=v end
                    end
                end
            end
            local rt=c.ret~=nil and shapeOf(c.ret.values and c.ret.values["1"] or c.ret) or (c.retText~=nil and "text" or "none")
            rets[rt]=(rets[rt] or 0)+1
            local at=tostring(c.argsText or ""):gsub("%-?%d+%.?%d*","#"):sub(1,50)
            local ao=argOut[at]
            if not ao and #order>0 then
                local cnt=0 for _ in pairs(argOut) do cnt=cnt+1 end
                if cnt<12 then ao={args=at,calls=0,changed=0,failed=0};argOut[at]=ao end
            end
            if ao then
                ao.calls=ao.calls+1
                if c.outcome=="state_changed" then ao.changed=ao.changed+1 elseif c.outcome=="failure_message" then ao.failed=ao.failed+1 end
            end
            for _,nt in ipairs(type(c.notices)=="table" and c.notices or {}) do
                if type(nt)=="table" and nt.kind=="failure" and nt.text then errs[tostring(nt.text):sub(1,60)]=(errs[tostring(nt.text):sub(1,60)] or 0)+1 end
            end
            if type(c.stateDiff)=="table" then for k in pairs(c.stateDiff) do keyHits[k]=(keyHits[k] or 0)+1 end end
        end
        local pl={}
        for _,p in pairs(params) do
            local ty={}
            for t,cn in pairs(p.types) do ty[#ty+1]=t.."×"..cn end
            table.sort(ty)
            pl[#pl+1]={pos=p.pos,types=table.concat(ty,","),distinct=p.nd,min=p.min,max=p.max,constant=p.nd==1 or nil}
        end
        table.sort(pl,function(a,b) return a.pos<b.pos end)
        local ao={}
        for _,x in pairs(argOut) do ao[#ao+1]=x end
        table.sort(ao,function(a,b) if a.calls~=b.calls then return a.calls>b.calls end return a.args<b.args end)
        local el={}
        for t,cn in pairs(errs) do el[#el+1]={text=t,count=cn} end
        table.sort(el,function(a,b) if a.count~=b.count then return a.count>b.count end return a.text<b.text end)
        local kl={}
        for k,cn in pairs(keyHits) do kl[#kl+1]={key=k,calls=cn} end
        table.sort(kl,function(a,b) if a.calls~=b.calls then return a.calls>b.calls end return a.key<b.key end)
        local hist={}
        for j=math.max(1,#l-perRemote+1),#l do
            local c=l[j]
            local diff={}
            if type(c.stateDiff)=="table" then
                local ks={}
                for k in pairs(c.stateDiff) do ks[#ks+1]=k end
                table.sort(ks)
                for _,k in ipairs(ks) do
                    local d=c.stateDiff[k]
                    if #diff<4 and type(d)=="table" then diff[#diff+1]=tostring(k)..": "..tostring(d.before).."→"..tostring(d.after) end
                end
            end
            local fail
            for _,nt in ipairs(type(c.notices)=="table" and c.notices or {}) do if type(nt)=="table" and nt.kind=="failure" then fail=tostring(nt.text):sub(1,60);break end end
            hist[#hist+1]={callIndex=c.callIndex,clock=ck(c),args=tostring(c.argsText or ""):sub(1,80),ret=c.retText and tostring(c.retText):sub(1,60) or nil,outcome=c.outcome,latency=c.latency,window=c.window,
                diff=diff,failure=fail,stillChanging=c.settleOpen,confounded=c.concurrentCalls}
        end
        local sortedLat=lat
        table.sort(sortedLat)
        out[rm]={total=#l,shown=#hist,params=pl,returns=rets,outcomes=outcomes,argOutcomes=ao,errors=cap(el,4),keysChanged=cap(kl,5),
            latency=#sortedLat>0 and {median=median(sortedLat),p90=sortedLat[math.max(1,math.ceil(#sortedLat*0.9))],max=sortedLat[#sortedLat]} or nil,history=hist}
    end
    return out
end

-- Evidence Graph: Remote -> State -> Gameplay (co che) -> Finding (bat thuong / nguyen nhan / AI). Moi canh co so lan, ty le va call dan chung.
function IN.evidenceGraph(mechs,anomalies,calls,ST,opts)
    opts=opts or {}
    local g={nodes={},edges={},out={},inn={}}
    local function node(id,kind,label)
        local x=g.nodes[id]
        if not x then x={id=id,kind=kind,label=label or id};g.nodes[id]=x end
        return x
    end
    local function edge(a,b,kind,n,of,calls_)
        local e={from=a,to=b,kind=kind,n=n,of=of,strength=(of and of>0) and r2(n/of) or nil,calls=calls_}
        g.edges[#g.edges+1]=e
        local i=#g.edges
        g.out[a]=g.out[a] or {};g.out[a][#g.out[a]+1]=i
        g.inn[b]=g.inn[b] or {};g.inn[b][#g.inn[b]+1]=i
        return e
    end
    local causal={}
    for _,x in ipairs(opts.causal and opts.causal.results or {}) do causal[tostring(x.remote).."|"..tostring(x.key)]=x.verdict end
    local total,hits,conf,ex={}, {}, {}, {}
    for _,c in ipairs(sortedObserved(calls)) do
        local rm=tostring(c.remote)
        total[rm]=(total[rm] or 0)+1
        if type(c.stateDiff)=="table" then
            for k,d in pairs(c.stateDiff) do
                if type(d)=="table" then
                    local id=rm.."|"..k
                    hits[id]=(hits[id] or 0)+1
                    if c.concurrentCalls then conf[id]=(conf[id] or 0)+1 end
                    local l=ex[id]
                    if not l then l={};ex[id]=l end
                    if #l<5 and c.callIndex then l[#l+1]=c.callIndex end
                end
            end
        end
    end
    local rs={}
    for id,h in pairs(hits) do
        local rm,k=id:match("^(.-)|(.+)$")
        rs[#rs+1]={rm=rm,key=k,hits=h,id=id}
    end
    table.sort(rs,function(a,b) if a.hits~=b.hits then return a.hits>b.hits end return a.id<b.id end)
    for i,x in ipairs(rs) do
        if i>150 then break end
        node("R:"..x.rm,"remote",lastSeg(x.rm));node("S:"..x.key,"state",x.key)
        local e=edge("R:"..x.rm,"S:"..x.key,"changes",x.hits,total[x.rm],ex[x.id])
        e.confounded=conf[x.id]
        e.causal=causal[x.rm.."|"..x.key]
        e.confidence=(x.hits>=5 and (e.strength or 0)>=0.8) and "strong" or ((x.hits>=3 and (e.strength or 0)>=0.5) and "moderate" or "weak")
    end
    for _,m in ipairs(mechs or {}) do
        if type(m)=="table" and m.system then
            local gid="G:"..tostring(m.system)
            local added=false
            for _,k in ipairs(m.stateKeys or {}) do
                if g.nodes["S:"..k] then node(gid,"gameplay",tostring(m.system));edge("S:"..k,gid,"drives",1,nil,nil);added=true end
            end
            for _,p in ipairs(m.remotes or {}) do
                if g.nodes["R:"..tostring(p)] then node(gid,"gameplay",tostring(m.system));edge("R:"..tostring(p),gid,"part_of",total[tostring(p)] or 0,nil,nil);added=true end
            end
            if added then
                local rc=m.rootCauses and m.rootCauses[1]
                if rc and rc.candidates and rc.candidates[1] then
                    local fid="F:rc:"..tostring(m.system)
                    node(fid,"finding",tostring(rc.candidates[1].cause or "root_cause"):sub(1,40))
                    edge(gid,fid,"root_cause",1,nil,nil)
                end
            end
        end
    end
    for i,a in ipairs(anomalies or {}) do
        if i>20 then break end
        local fid="F:an:"..i
        local linked=false
        for _,m in ipairs(mechs or {}) do
            local gid="G:"..tostring(m.system)
            if g.nodes[gid] then
                local hit=false
                if a.remote then for _,p in ipairs(m.remotes or {}) do if tostring(p)==tostring(a.remote) then hit=true end end end
                if not hit and a.key then for _,k in ipairs(m.stateKeys or {}) do if k==a.key then hit=true end end end
                if hit then
                    node(fid,"finding",tostring(a.type))
                    edge(gid,fid,"anomaly",1,nil,nil)
                    linked=true
                end
            end
        end
        if not linked and a.remote and g.nodes["R:"..tostring(a.remote)] then
            node(fid,"finding",tostring(a.type))
            edge("R:"..tostring(a.remote),fid,"anomaly",1,nil,nil)
        end
    end
    local nn,deg=0,{}
    for id in pairs(g.nodes) do nn=nn+1 end
    return g,nn
end
-- chuoi bang chung Remote -> State -> Gameplay -> Finding, xep hang theo do manh va do day bang chung
function IN.graphChains(g,limit)
    limit=limit or 8
    local chains={}
    for ei,e in ipairs(g.edges) do
        if e.kind=="changes" then
            for _,gi in ipairs(g.out[e.to] or {}) do
                local ge=g.edges[gi]
                if ge.kind=="drives" then
                    local gameplay=ge.to
                    local finds,aiLabel={}, nil
                    for _,fi in ipairs(g.out[gameplay] or {}) do
                        local fe=g.edges[fi]
                        if g.nodes[fe.to] and g.nodes[fe.to].kind=="finding" then finds[#finds+1]=g.nodes[fe.to].label end
                        if g.nodes[fe.to] and g.nodes[fe.to].kind=="ai" then aiLabel=g.nodes[fe.to].label end
                    end
                    chains[#chains+1]={remote=g.nodes[e.from].label,remoteId=e.from,key=g.nodes[e.to].label,system=g.nodes[gameplay].label,systemId=gameplay,
                        hits=e.n,of=e.of,strength=e.strength,confidence=e.confidence,causal=e.causal,confounded=e.confounded,calls=e.calls,findings=cap(finds,3),ai=aiLabel,
                        rank=(e.strength or 0)*math.min(e.n,10)}
                end
            end
        end
    end
    table.sort(chains,function(a,b) if a.rank~=b.rank then return a.rank>b.rank end return a.remote..a.key..a.system<b.remote..b.key..b.system end)
    return cap(chains,limit)
end
-- truy van quanh 1 nut: cac chuoi di qua nut do (ten day du hoac nhan)
function IN.graphAround(g,nodeId,limit)
    local out={}
    for _,c in ipairs(IN.graphChains(g,200)) do
        if c.remoteId==nodeId or c.systemId==nodeId or ("S:"..c.key)==nodeId then out[#out+1]=c end
        if #out>=(limit or 8) then break end
    end
    return out
end
-- gan ket luan AI vao do thi (sau khi AI tra loi): Gameplay -> AI, kem do tin cay da bi ha neu co
function IN.graphAddAI(g,aiMechs,mergedMechs)
    if type(g)~="table" then return 0 end
    local n=0
    for _,m in ipairs(mergedMechs or {}) do
        local id="AI:"..tostring(type(m)=="table" and m.system)
        if type(m)=="table" and m.ai and g.nodes["G:"..tostring(m.system)] and not g.nodes[id] then
            g.nodes[id]={id=id,kind="ai",label=tostring(m.ai.confidence or "HYPOTHESIS")..(m.ai.downgraded and " (hạ)" or "")}
            local e={from="G:"..tostring(m.system),to=id,kind="ai_claim",n=1}
            g.edges[#g.edges+1]=e
            g.out[e.from]=g.out[e.from] or {};g.out[e.from][#g.out[e.from]+1]=#g.edges
            g.inn[id]={#g.edges}
            n=n+1
        end
    end
    return n
end

RUM.Tests.add("intel.do tin cay du lieu: phan hang lan goi, state ngoai cua so, goi y cua so, trung lap",function()
    local calls={
        {remote="A",observed=true,clock=10,preState={X=1},stateDiff={X={before=1,after=2}},outcome="state_changed",latency=0.3,window=2,settle=0.5},
        {remote="A",observed=true,clock=20,preState={X=2},stateDiff={X={before=2,after=3}},outcome="state_changed",latency=0.3,window=2,settle=2,settleOpen=true},
        {remote="B",observed=true,clock=30,stateDiff={},outcome="no_change",concurrentCalls=2},
        {remote="C",observed=true,clock=40,preState={},stateDiff={},outcome="no_change",argsText="x"},
        {remote="C",observed=true,clock=40.01,preState={},stateDiff={},outcome="no_change",argsText="x"},
    }
    local ST={log={{c=10.5,k="X",from=1,to=2},{c=20.5,k="X",from=2,to=3},{c=90,k="Y",from=0,to=1},{c=95,k="Y",from=1,to=2}}}
    local r=IN.reliability(calls,ST,{window=2})
    if r.calls~=5 or r.grades.unreliable~=1 or r.grades.qualified~=2 or r.grades.reliable~=2 then return false,"hang "..tostring(r.grades.reliable)..","..tostring(r.grades.qualified)..","..tostring(r.grades.unreliable) end
    if r.missedStateChanges.unattributed~=2 or r.missedStateChanges.keys[1].key~="Y" then return false,"ngoai cua so" end
    if r.duplicateSuspects~=1 then return false,"trung lap" end
    local hasExt=false for _,a in ipairs(r.actions) do if a.code=="extend_window" then hasExt=true end end
    if not hasExt then return false,"goi y cua so" end
    return IN.reliability({},nil).status=="NO_DATA","rong"
end)
RUM.Tests.add("intel.explorer pro: chi muc cay, doi tuong + lich su, tim kiem co bo loc",function()
    local objs={
        ["Workspace.Map.Door"]={rec={className="Part",category="geometry",properties={Transparency=0.5,Anchored=true},attributes={Locked=true}},changes=2,appearances=1,present=true,log={{scan=2,fields={{field="properties.Transparency",before=0,after=0.5}}}}},
        ["Workspace.Map.Key"]={rec={className="Tool",category="item",properties={Name="Key"}},changes=0,appearances=1,present=true},
        ["Workspace.Spawn"]={rec={className="SpawnLocation",properties={}},changes=0,appearances=1,present=true},
    }
    local idx=IN.explorerIndex(objs)
    local root=IN.exChildren(idx,objs,"",10)
    if #root~=1 or root[1].name~="Workspace" or root[1].children~=2 then return false,"goc" end
    local map=IN.exChildren(idx,objs,"Workspace.Map",10)
    if #map~=2 or map[1].name~="Door" or map[1].class~="Part" or map[1].changes~=2 then return false,"con" end
    local o=IN.exObject(objs,"Workspace.Map.Door",12)
    if o.propertyTotal~=2 or o.properties[1].name~="Anchored" or o.historyTotal~=1 or o.history[1].fields[1].field~="properties.Transparency" or o.attributes[1].name~="Locked" then return false,"doi tuong" end
    local r,tot=IN.searchPro(objs,"class:part changed",10)
    if tot~=1 or r[1].key~="Workspace.Map.Door" then return false,"loc lop+doi" end
    local r2_=IN.searchPro(objs,"prop:transparency val:0.5",10)
    if #r2_~=1 or not r2_[1].match then return false,"loc thuoc tinh" end
    return #IN.searchPro(objs,"",10)==0 and IN.exObject(objs,"nope")==nil,"rong"
end)
RUM.Tests.add("intel.remote inspector: tham so, ket qua tra ve, ket qua theo tham so, loi, lich su",function()
    local calls={}
    for i=1,6 do
        calls[#calls+1]={callIndex=i,remote="G.Buy",observed=true,clock=i,outcome=(i%2==0) and "state_changed" or "failure_message",argsText="item"..i.." x"..i,
            args={argc=2,values={["1"]="sword",["2"]=i}},ret={argc=1,values={["1"]=true}},retText="true",latency=0.2,window=2,
            stateDiff=(i%2==0) and {Coins={before=i,after=i-1}} or {},notices=(i%2==1) and {{kind="failure",text="Not enough"}} or {}}
    end
    local r=IN.remoteInspector(calls,nil,{perRemote=4})["G.Buy"]
    if r.total~=6 or r.shown~=4 or #r.params~=2 or r.params[1].constant~=true or r.params[2].min~=1 or r.params[2].max~=6 then return false,"tham so" end
    if r.returns.boolean~=6 or r.outcomes.state_changed~=3 or r.errors[1].text~="Not enough" or r.errors[1].count~=3 then return false,"ket qua" end
    if r.keysChanged[1].key~="Coins" or r.history[4].callIndex~=6 or r.history[4].ret~="true" or not r.argOutcomes[1] then return false,"lich su" end
    return r.latency.median==0.2,"tre"
end)
RUM.Tests.add("intel.evidence graph: Remote->State->Gameplay->Finding, chuoi xep hang, truy van, AI",function()
    local calls={}
    for i=1,6 do calls[#calls+1]={callIndex=i,remote="G.Buy",observed=true,clock=i,outcome="state_changed",stateDiff={Coins={before=i,after=i-1}}} end
    calls[#calls+1]={callIndex=7,remote="G.Buy",observed=true,clock=7,outcome="no_change",stateDiff={}}
    calls[#calls+1]={callIndex=8,remote="G.Ping",observed=true,clock=8,outcome="state_changed",stateDiff={Ping={before=0,after=1}}}
    local mechs={{system="Shop",remotes={"G.Buy"},stateKeys={"Coins"},rootCauses={{candidates={{cause="missing_cost"}}}}}}
    local an={{type="negative_balance",remote="G.Buy",key="Coins"}}
    local g,nn=IN.evidenceGraph(mechs,an,calls,nil,{causal={results={{remote="G.Buy",key="Coins",verdict="associated_beyond_background"}}}})
    if nn<5 then return false,"nut "..nn end
    local ch=IN.graphChains(g,5)
    local c=ch[1]
    if not c or c.remote~="Buy" or c.key~="Coins" or c.system~="Shop" or c.hits~=6 or c.of~=7 or c.confidence~="strong" or c.causal~="associated_beyond_background" then return false,"chuoi" end
    if #c.findings<1 or #c.calls~=5 then return false,"finding/call" end
    if #IN.graphAround(g,"S:Coins",5)~=1 or #IN.graphAround(g,"S:Ping",5)~=0 then return false,"truy van" end
    local n=IN.graphAddAI(g,nil,{{system="Shop",ai={confidence="HYPOTHESIS",downgraded="x"}}})
    return n==1 and g.nodes["AI:Shop"]~=nil,"ai"
end)

-- ---------- 13) Remote Pro / Remote->State (quy cho tung su kien) / Sequence / Behavior / Validation (V10.10) ----------
-- Chi doc calls/ST da thu; moi quy tac la gia thuyet quan sat phia client. Quy tac duoc doi chieu voi (a) nhan xao tron
-- (kiem dinh hoan vi) va (b) chia doi du lieu theo thoi gian (xuat hien o ca hai nua moi tinh la tai lap).
do
local function sortedAll(calls)
    local l={}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil and (tonumber(c.clock) or tonumber(c.t)) then l[#l+1]=c end
    end
    table.sort(l,function(a,b) local x,y=ck(a),ck(b) if x~=y then return x<y end return (a.callIndex or 0)<(b.callIndex or 0) end)
    return l
end
local function lastBefore(clocks,t)
    local lo,hi,ans=1,#clocks,0
    while lo<=hi do
        local mid=math.floor((lo+hi)/2)
        if clocks[mid]<t then ans=mid;lo=mid+1 else hi=mid-1 end
    end
    return ans
end
local function isSucc(c) return c.outcome=="state_changed" end
local function med(t)
    if #t==0 then return nil end
    local s={} for i,v in ipairs(t) do s[i]=v end
    table.sort(s)
    return r2(median(s))
end
-- cay quyet dinh 1 nut: nguong tot nhat tach thanh cong / that bai theo 1 bien so
local function stump(xs,ys)
    local n=#xs
    if n<6 then return nil end
    local idx={}
    for i=1,n do idx[i]=i end
    table.sort(idx,function(a,b) if xs[a]~=xs[b] then return xs[a]<xs[b] end return a<b end)
    local totalPos=0
    for i=1,n do if ys[i] then totalPos=totalPos+1 end end
    local totalNeg=n-totalPos
    local best
    local posB,negB=0,0
    for k=1,n-1 do
        local i=idx[k]
        if ys[i] then posB=posB+1 else negB=negB+1 end
        local a,b=xs[idx[k]],xs[idx[k+1]]
        if a~=b then
            local ge=(negB+(totalPos-posB))/n
            local lt=(posB+(totalNeg-negB))/n
            local dir,acc=">=",ge
            if lt>ge then dir,acc="<",lt end
            if not best or acc>best.acc then best={thr=(a+b)/2,dir=dir,acc=acc,lo=a,hi=b} end
        end
    end
    if best then best.n=n;best.pos=totalPos;best.baseline=math.max(totalPos,totalNeg)/n end
    return best
end
-- kiem dinh hoan vi: nhan xao tron ngau nhien (hat giong co dinh) dat do chinh xac >= quan sat bao nhieu lan
local function permP(xs,ys,obs,runs)
    runs=runs or 60
    local seed=(#xs*7919+13)%2147483647
    local function rnd(n) seed=(seed*48271)%2147483647 return seed%n+1 end
    local y={}
    for i,v in ipairs(ys) do y[i]=v end
    local ge=0
    for _=1,runs do
        for i=#y,2,-1 do local j=rnd(i) y[i],y[j]=y[j],y[i] end
        local s=stump(xs,y)
        if s and s.acc>=obs-1e-9 then ge=ge+1 end
    end
    return r2((ge+1)/(runs+1))
end
local function groupByRemote(list)
    local by,order={}, {}
    for _,c in ipairs(list) do
        local rm=tostring(c.remote)
        local l=by[rm]
        if not l then l={};by[rm]=l;order[#order+1]=rm end
        l[#l+1]=c
    end
    table.sort(order,function(a,b) if #by[a]~=#by[b] then return #by[a]>#by[b] end return a<b end)
    return by,order
end

-- Remote Pro: nhat ky su kien chuan hoa (tham so, ket qua, thoi diem, tac nhan kich hoat, noi goi) + do day du + lech tham so
function IN.remoteLog(calls,opts)
    opts=opts or {}
    local list=sortedAll(calls)
    local n=#list
    if n==0 then return {status="NO_DATA",total=0,notes={"Chưa ghi nhận lần gọi remote nào."}} end
    local have={args=0,ret=0,trigger=0,caller=0,outcome=0,observed=0}
    local drift,argc={}, {}
    local events={}
    local gaps={}
    for i,c in ipairs(list) do
        if c.argsText~=nil then have.args=have.args+1 end
        if c.retText~=nil then have.ret=have.ret+1 end
        if type(c.trigger)=="table" then have.trigger=have.trigger+1 end
        if type(c.caller)=="table" then have.caller=have.caller+1 end
        if c.outcome~=nil then have.outcome=have.outcome+1 end
        if c.observed==true then have.observed=have.observed+1 end
        local rm=tostring(c.remote)
        local vals=type(c.args)=="table" and type(c.args.values)=="table" and c.args.values or nil
        local ac=type(c.args)=="table" and c.args.argc or nil
        if ac then
            local a=argc[rm]
            if not a then a={};argc[rm]=a end
            a[ac]=(a[ac] or 0)+1
        end
        if vals then
            for pos,v in pairs(vals) do
                local t=type(v)=="table" and tostring(v._t or "table") or type(v)
                local key=rm.."|"..tostring(pos)
                local d=drift[key]
                if not d then d={remote=rm,pos=tonumber(pos) or 0,types={}};drift[key]=d end
                d.types[t]=(d.types[t] or 0)+1
            end
        end
        local p=list[i-1]
        if p and ck(c)-ck(p)>10 and #gaps<5 then gaps[#gaps+1]={afterClock=r2(ck(p)),seconds=r2(ck(c)-ck(p))} end
    end
    for i=math.max(1,n-(opts.limit or 40)+1),n do
        local c=list[i]
        local trg
        if type(c.trigger)=="table" then trg=tostring(c.trigger.kind or "?")..":"..tostring(c.trigger.label or c.trigger.path or "?"):sub(1,24) end
        local cl
        if type(c.caller)=="table" then cl=tostring(c.caller.script or c.caller.source or "?"):sub(-24)..":"..tostring(c.caller.line or "?") end
        events[#events+1]={callIndex=c.callIndex,clock=r2(ck(c)),remote=tostring(c.remote),method=c.method,args=tostring(c.argsText or ""):sub(1,70),ret=c.retText and tostring(c.retText):sub(1,50) or nil,
            outcome=c.outcome,latency=c.latency,trigger=trg,caller=cl,observed=c.observed==true}
    end
    local dl={}
    for _,d in pairs(drift) do
        local nt=0 for _ in pairs(d.types) do nt=nt+1 end
        if nt>1 then
            local ty={}
            for t,cn in pairs(d.types) do ty[#ty+1]=t.."×"..cn end
            table.sort(ty)
            dl[#dl+1]={remote=d.remote,pos=d.pos,types=table.concat(ty,", ")}
        end
    end
    table.sort(dl,function(a,b) if a.remote~=b.remote then return a.remote<b.remote end return a.pos<b.pos end)
    local al={}
    for rm,a in pairs(argc) do
        local k=0 for _ in pairs(a) do k=k+1 end
        if k>1 then al[#al+1]={remote=rm,counts=a} end
    end
    table.sort(al,function(a,b) return a.remote<b.remote end)
    local comp={}
    for k,v in pairs(have) do comp[k]=r2(v/n) end
    local notes={}
    if comp.ret<0.5 then notes[#notes+1]="Dưới 50% lần gọi có giá trị trả về: remote dạng FireServer không trả về, hoặc chưa hook InvokeServer." end
    if comp.trigger<0.3 then notes[#notes+1]="Ít lần gọi gắn được với thao tác giao diện ngay trước đó (≤1.5s): điều kiện kích hoạt chủ yếu chưa rõ." end
    return {status="OBSERVED_LOG",total=n,completeness=comp,events=events,paramDrift=cap(dl,6),argCountVaries=cap(al,4),captureGaps=gaps,notes=notes,
        scope="Ghi nhận chỉ trong môi trường được cấp quyền kiểm thử; nhật ký gồm tham số, thời điểm, kết quả quan sát phía client."}
end

-- Remote -> State theo TUNG su kien trang thai: ai la ung vien, doc quyen hay mo ho, do tre, huong va do lon thay doi
function IN.attribution(calls,ST,opts)
    opts=opts or {}
    local W=tonumber(opts.window) or 4
    local obs=sortedObserved(calls)
    local ev={}
    for _,e in ipairs(ST and ST.log or {}) do if type(e)=="table" and e.k and not e.ui and not e.noisy then ev[#ev+1]=e end end
    if #ev==0 or #obs==0 then return {status="NO_DATA",events=#ev,edges={},notes={"Cần cả lần gọi quan sát được và sự kiện state."}} end
    table.sort(ev,function(a,b) return (tonumber(a.c) or 0)<(tonumber(b.c) or 0) end)
    local per,keyTot,keyUn={}, {}, {}
    local exclusive,ambiguous,unattr=0,0,0
    local lo=1
    local function stat(rm,k)
        local id=rm.."|"..k
        local x=per[id]
        if not x then x={remote=rm,key=k,exclusive=0,confirmed=0,ambiguous=0,lags={},deltas={}};per[id]=x end
        return x
    end
    for _,e in ipairs(ev) do
        local t=tonumber(e.c) or 0
        while lo<=#obs and ck(obs[lo])<t-W do lo=lo+1 end
        local cands,j={}, lo
        while j<=#obs and ck(obs[j])<=t do cands[#cands+1]=obs[j];j=j+1 end
        keyTot[e.k]=(keyTot[e.k] or 0)+1
        local rems,confirmed,remSet,confSet={}, {}, {}, {}
        for _,c in ipairs(cands) do
            local rm=tostring(c.remote)
            if not remSet[rm] then remSet[rm]=true;rems[#rems+1]=rm end
            if type(c.stateDiff)=="table" and c.stateDiff[e.k]~=nil and not confSet[rm] then confSet[rm]=true;confirmed[#confirmed+1]=rm end
        end
        local who,conf
        if #confirmed==1 then who=confirmed[1];conf=true elseif #confirmed==0 and #rems==1 then who=rems[1] end
        if who then
            exclusive=exclusive+1
            local x=stat(who,e.k)
            x.exclusive=x.exclusive+1
            if conf then x.confirmed=x.confirmed+1 end
            for q=#cands,1,-1 do
                if tostring(cands[q].remote)==who then x.lags[#x.lags+1]=t-ck(cands[q]);break end
            end
            if type(e.from)=="number" and type(e.to)=="number" then x.deltas[#x.deltas+1]=e.to-e.from end
        elseif #rems>1 then
            ambiguous=ambiguous+1
            for _,rm in ipairs(rems) do local x=stat(rm,e.k);x.ambiguous=x.ambiguous+1 end
        else
            unattr=unattr+1
            keyUn[e.k]=(keyUn[e.k] or 0)+1
        end
    end
    local edges={}
    for _,x in pairs(per) do
        local d
        if #x.deltas>0 then
            local up,down,sum,same=0,0,0,true
            for i,v in ipairs(x.deltas) do
                if v>0 then up=up+1 elseif v<0 then down=down+1 end
                sum=sum+v
                if v~=x.deltas[1] then same=false end
            end
            d={mean=r2(sum/#x.deltas),direction=(down==0 and up>0) and "increase" or ((up==0 and down>0) and "decrease" or "mixed"),constant=same or nil,n=#x.deltas}
        end
        local lg
        if #x.lags>0 then
            local s={} for i,v in ipairs(x.lags) do s[i]=v end
            table.sort(s)
            lg={median=r2(median(s)),min=r2(s[1]),max=r2(s[#s])}
        end
        edges[#edges+1]={remote=x.remote,key=x.key,exclusive=x.exclusive,confirmed=x.confirmed,ambiguous=x.ambiguous,share=r2(x.exclusive/(keyTot[x.key] or 1)),lag=lg,delta=d,
            strength=(x.confirmed>=3 and "strong") or (x.exclusive>=3 and "moderate") or "weak"}
    end
    table.sort(edges,function(a,b) if a.exclusive~=b.exclusive then return a.exclusive>b.exclusive end if a.ambiguous~=b.ambiguous then return a.ambiguous<b.ambiguous end return a.remote..a.key<b.remote..b.key end)
    local un={}
    for k,v in pairs(keyUn) do un[#un+1]={key=k,events=v,of=keyTot[k]} end
    table.sort(un,function(a,b) if a.events~=b.events then return a.events>b.events end return a.key<b.key end)
    return {status="OBSERVED_ATTRIBUTION",events=#ev,exclusive=exclusive,ambiguous=ambiguous,unattributed=unattr,exclusiveShare=r2(exclusive/#ev),edges=cap(edges,12),allEdges=#edges,unattributedKeys=cap(un,5),window=W,
        note="Độc quyền = chỉ một remote nằm trong cửa sổ trước sự kiện (hoặc chỉ một remote có diff chứa khóa đó). Mơ hồ = nhiều remote; không chia đều bằng chứng."}
end

-- Sequence Analyzer: chuoi 2-3 hanh dong, nhip thoi gian, dieu kien tien quyet, rang buoc thu tu, tac nhan kich hoat
function IN.sequences(calls,opts)
    opts=opts or {}
    local maxGap=tonumber(opts.maxGap) or 3
    local preW=tonumber(opts.preWindow) or 10
    local list=sortedAll(calls)
    if #list<6 then return {status="NO_DATA",calls=#list,notes={"Cần ít nhất 6 lần gọi."}} end
    local cnt={}
    for _,c in ipairs(list) do local rm=tostring(c.remote);cnt[rm]=(cnt[rm] or 0)+1 end
    local seq={}
    local function addSeq(parts,gs)
        local key=table.concat(parts,"→")
        local s=seq[key]
        if not s then s={parts=parts,n=0,gaps={}};seq[key]=s end
        s.n=s.n+1
        for _,g in ipairs(gs) do if #s.gaps<60 then s.gaps[#s.gaps+1]=g end end
    end
    for i=2,#list do
        local g1=ck(list[i])-ck(list[i-1])
        if g1<=maxGap then
            addSeq({tostring(list[i-1].remote),tostring(list[i].remote)},{g1})
            if i>=3 then
                local g0=ck(list[i-1])-ck(list[i-2])
                if g0<=maxGap then addSeq({tostring(list[i-2].remote),tostring(list[i-1].remote),tostring(list[i].remote)},{g0,g1}) end
            end
        end
    end
    local freq={}
    for key,s in pairs(seq) do
        if s.n>=3 then
            local first=cnt[s.parts[1]] or s.n
            local gm=med(s.gaps)
            local lo,hi=math.huge,-math.huge
            for _,g in ipairs(s.gaps) do if g<lo then lo=g end if g>hi then hi=g end end
            local names={}
            for i,p in ipairs(s.parts) do names[i]=lastSeg(p) end
            freq[#freq+1]={sequence=table.concat(names,"→"),remotes=s.parts,count=s.n,probability=r2(math.min(1,s.n/first)),gapMedian=gm,regular=(gm and gm>0 and (hi-lo)/gm<=0.5) or nil,length=#s.parts}
        end
    end
    table.sort(freq,function(a,b) if a.length~=b.length then return a.length>b.length end if a.count~=b.count then return a.count>b.count end return a.sequence<b.sequence end)
    -- dieu kien tien quyet: B thanh cong khi co A ngay truoc (<= preW) so voi khong co A
    local by,order=groupByRemote(list)
    local clocks={}
    for rm,l in pairs(by) do
        local cs={}
        for i,c in ipairs(l) do cs[i]=ck(c) end
        clocks[rm]=cs
    end
    local pre,ord={}, {}
    local candA={}
    for i,rm in ipairs(order) do if i<=12 and cnt[rm]>=3 then candA[#candA+1]=rm end end
    for bi,B in ipairs(order) do
        if bi>10 then break end
        local obsB={}
        for _,c in ipairs(by[B]) do if c.observed==true and c.outcome~=nil then obsB[#obsB+1]=c end end
        if #obsB>=6 then
            for _,A in ipairs(candA) do
                if A~=B then
                    local nW,sW,nO,sO=0,0,0,0
                    for _,c in ipairs(obsB) do
                        local idx=lastBefore(clocks[A],ck(c))
                        local has=idx>0 and ck(c)-clocks[A][idx]<=preW
                        if has then nW=nW+1;if isSucc(c) then sW=sW+1 end else nO=nO+1;if isSucc(c) then sO=sO+1 end end
                    end
                    if nW>=3 and nO>=3 then
                        local rw,ro=sW/nW,sO/nO
                        if rw-ro>=0.4 then pre[#pre+1]={remote=B,requires=A,withPrior={n=nW,success=sW},withoutPrior={n=nO,success=sO},lift=r2(rw-ro),pattern=("%s thành công %d/%d khi %s xảy ra ≤%ss trước, %d/%d khi không"):format(lastSeg(B),sW,nW,lastSeg(A),tostring(preW),sO,nO)} end
                    elseif nO==0 and nW>=5 then
                        ord[#ord+1]={remote=B,after=A,n=nW,pattern=("%s luôn có %s xảy ra ≤%ss trước (%d/%d lần)"):format(lastSeg(B),lastSeg(A),tostring(preW),nW,nW)}
                    end
                end
            end
        end
    end
    table.sort(pre,function(a,b) if a.lift~=b.lift then return a.lift>b.lift end return a.remote..a.requires<b.remote..b.requires end)
    table.sort(ord,function(a,b) if a.n~=b.n then return a.n>b.n end return a.remote..a.after<b.remote..b.after end)
    -- tac nhan kich hoat (thao tac giao dien ngay truoc lan goi)
    local trig={}
    for _,B in ipairs(order) do
        local tc,tot,ages={}, 0,{}
        for _,c in ipairs(by[B]) do
            tot=tot+1
            if type(c.trigger)=="table" then
                local k=tostring(c.trigger.kind or "?")..":"..tostring(c.trigger.label or c.trigger.path or "?"):sub(1,24)
                tc[k]=(tc[k] or 0)+1
                if type(c.trigger.ageSeconds)=="number" then ages[#ages+1]=c.trigger.ageSeconds end
            end
        end
        local bk,bn
        for k,v in pairs(tc) do if not bn or v>bn or (v==bn and k<bk) then bk,bn=k,v end end
        if bn and tot>=3 and bn/tot>=0.5 then trig[#trig+1]={remote=B,trigger=bk,count=bn,of=tot,ageMedian=med(ages)} end
        if #trig>=6 then break end
    end
    return {status="OBSERVED_SEQUENCES",calls=#list,frequent=cap(freq,8),preconditions=cap(pre,6),orderings=cap(ord,6),triggers=trig,
        note="Tiền quyết/thứ tự là tương quan về thời gian trong dữ liệu đã ghi; cần thử có kiểm soát trong Studio được cấp quyền để khẳng định."}
end

-- Behavior Intelligence: cooldown, dieu kien thanh cong theo state / tham so; moi quy tac kem ty le so voi nen va p-value hoan vi
function IN.behavior(calls,ST,opts)
    opts=opts or {}
    local minCalls=tonumber(opts.minCalls) or 8
    local obs=sortedObserved(calls)
    local by,order=groupByRemote(obs)
    local rules,remotes={}, 0
    for ri,rm in ipairs(order) do
        if ri>10 then break end
        local all=by[rm]
        if #all>=minCalls then
            remotes=remotes+1
            local l={}
            for i=math.max(1,#all-199),#all do l[#l+1]=all[i] end
            local mine={}
            local succ=0
            for _,c in ipairs(l) do if isSucc(c) then succ=succ+1 end end
            -- cooldown: thoi gian ke tu lan thanh cong truoc
            do
                local xs,ys,lastS={}, {}, nil
                for _,c in ipairs(l) do
                    if lastS then xs[#xs+1]=ck(c)-lastS;ys[#ys+1]=isSucc(c) end
                    if isSucc(c) then lastS=ck(c) end
                end
                local s=stump(xs,ys)
                if s and s.dir==">=" and s.acc>=0.85 and s.acc-s.baseline>=0.15 then
                    local failBelow,succAbove=0,0
                    for i,x in ipairs(xs) do
                        if not ys[i] and x<s.thr then failBelow=failBelow+1 end
                        if ys[i] and x>=s.thr then succAbove=succAbove+1 end
                    end
                    if failBelow>=2 and succAbove>=3 then
                        mine[#mine+1]={kind="cooldown",cond=("cách lần thành công trước ≥ %ss (ngưỡng nằm giữa %s và %s)"):format(tostring(r2(s.thr)),tostring(r2(s.lo)),tostring(r2(s.hi))),
                            seconds=r2(s.thr),lower=r2(s.lo),upper=r2(s.hi),accuracy=r2(s.acc),baseline=r2(s.baseline),n=s.n,p=permP(xs,ys,s.acc),tag="cooldown"}
                    end
                end
            end
            -- dieu kien theo state truoc khi goi
            do
                local keys={}
                for _,c in ipairs(l) do
                    if type(c.preState)=="table" then for k,v in pairs(c.preState) do if type(v)=="number" and v==v then keys[k]=true end end end
                end
                local kl={}
                for k in pairs(keys) do kl[#kl+1]=k end
                table.sort(kl)
                for ki,k in ipairs(kl) do
                    if ki>8 then break end
                    local xs,ys,seen,nd={}, {}, {}, 0
                    for _,c in ipairs(l) do
                        local v=type(c.preState)=="table" and c.preState[k]
                        if type(v)=="number" then
                            xs[#xs+1]=v;ys[#ys+1]=isSucc(c)
                            if not seen[v] then seen[v]=true;nd=nd+1 end
                        end
                    end
                    if nd>=3 and #xs>=minCalls then
                        local s=stump(xs,ys)
                        if s and s.acc>=0.85 and s.acc-s.baseline>=0.15 and s.pos>=3 and s.n-s.pos>=3 then
                            mine[#mine+1]={kind="state",key=k,cond=("thành công khi %s %s %s"):format(k,s.dir,tostring(r2(s.thr))),dir=s.dir,threshold=r2(s.thr),accuracy=r2(s.acc),baseline=r2(s.baseline),n=s.n,p=permP(xs,ys,s.acc),tag="state|"..k}
                        end
                    end
                end
            end
            -- dieu kien theo tham so
            do
                local pos={}
                for _,c in ipairs(l) do
                    local vals=type(c.args)=="table" and type(c.args.values)=="table" and c.args.values or nil
                    if vals then for p in pairs(vals) do pos[tostring(p)]=true end end
                end
                local pl={}
                for p in pairs(pos) do pl[#pl+1]=p end
                table.sort(pl)
                for pi,p in ipairs(pl) do
                    if pi>4 then break end
                    local xs,ys,strs={}, {}, {}
                    for _,c in ipairs(l) do
                        local v=type(c.args)=="table" and type(c.args.values)=="table" and c.args.values[p]
                        if type(v)=="number" and v==v then xs[#xs+1]=v;ys[#ys+1]=isSucc(c)
                        elseif type(v)=="string" then
                            local s=strs[v]
                            if not s then s={n=0,ok=0};strs[v]=s end
                            s.n=s.n+1;if isSucc(c) then s.ok=s.ok+1 end
                        end
                    end
                    local nd=0
                    do local seen={} for _,x in ipairs(xs) do if not seen[x] then seen[x]=true;nd=nd+1 end end end
                    if nd>=3 and #xs>=minCalls then
                        local s=stump(xs,ys)
                        if s and s.acc>=0.85 and s.acc-s.baseline>=0.15 and s.pos>=3 and s.n-s.pos>=3 then
                            mine[#mine+1]={kind="arg",pos=tonumber(p),cond=("thành công khi tham số #%s %s %s"):format(p,s.dir,tostring(r2(s.thr))),dir=s.dir,threshold=r2(s.thr),accuracy=r2(s.acc),baseline=r2(s.baseline),n=s.n,p=permP(xs,ys,s.acc),tag="arg|"..p}
                        end
                    end
                    local sk={}
                    for v,s in pairs(strs) do sk[#sk+1]=v end
                    table.sort(sk)
                    for _,v in ipairs(sk) do
                        local s=strs[v]
                        local on,ook=0,0
                        for _,v2 in ipairs(sk) do if v2~=v then on=on+strs[v2].n;ook=ook+strs[v2].ok end end
                        if s.n>=3 and on>=3 and s.ok/s.n-ook/on>=0.5 then
                            mine[#mine+1]={kind="arg_value",pos=tonumber(p),cond=("tham số #%s = %q thành công %d/%d, giá trị khác %d/%d"):format(p,v:sub(1,20),s.ok,s.n,ook,on),accuracy=r2((s.ok+(on-ook))/(s.n+on)),baseline=r2(math.max(succ,#l-succ)/#l),n=s.n+on,tag="argv|"..p.."|"..v:sub(1,20)}
                        end
                    end
                end
            end
            table.sort(mine,function(a,b) if a.accuracy~=b.accuracy then return a.accuracy>b.accuracy end return a.tag<b.tag end)
            for i,x in ipairs(mine) do
                if i<=4 then
                    x.remote=rm;x.successRate=r2(succ/#l);x.calls=#l
                    x.status="HYPOTHESIS"
                    x.key2=x.kind.."|"..rm.."|"..x.tag
                    rules[#rules+1]=x
                end
            end
        end
    end
    table.sort(rules,function(a,b) if a.accuracy~=b.accuracy then return a.accuracy>b.accuracy end return a.key2<b.key2 end)
    return {status="OBSERVED_BEHAVIOR",remotes=remotes,rules=cap(rules,12),total=#rules,
        note="Quy tắc là phân tách thành công/thất bại trong dữ liệu đã ghi; p là xác suất nhãn xáo trộn đạt độ chính xác tương đương (nhỏ = khó do ngẫu nhiên). Chưa phải logic server."}
end

-- Replay & Validation: chay lai bo phan tich tren du lieu da ghi, chia theo thoi gian; quy tac chi 'tai lap' khi xuat hien o CA HAI nua
local KEYFN={
    attribution=function(calls,ST)
        local r=IN.attribution(calls,ST,nil)
        local o={}
        for _,e in ipairs(r.edges or {}) do if e.exclusive>=2 then o[#o+1]={key="attr|"..e.remote.."|"..e.key,remote=e.remote} end end
        return o
    end,
    sequences=function(calls)
        local r=IN.sequences(calls,nil)
        local o={}
        for _,f in ipairs(r.frequent or {}) do o[#o+1]={key="seq|"..table.concat(f.remotes,">"),remote=f.remotes[1]} end
        for _,p in ipairs(r.preconditions or {}) do o[#o+1]={key="pre|"..p.remote.."|"..p.requires,remote=p.remote} end
        return o
    end,
    behavior=function(calls,ST)
        local r=IN.behavior(calls,ST,nil)
        local o={}
        for _,x in ipairs(r.rules or {}) do o[#o+1]={key=x.key2,remote=x.remote} end
        return o
    end,
}
IN.KEYFN=KEYFN
function IN.validate(calls,ST,opts)
    opts=opts or {}
    local list=sortedAll(calls)
    if #list<20 then return {status="TOO_FEW",calls=#list,analyzers={},notes={"Cần ≥20 lần gọi để chia dữ liệu theo thời gian."}} end
    local cut=ck(list[math.floor(#list*(opts.split or 0.6))])
    local A,B,sA,sB={}, {}, {log={}}, {log={}}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            if ck(c)<=cut then A[#A+1]=c else B[#B+1]=c end
        end
    end
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" then
            if (tonumber(e.c) or 0)<=cut then sA.log[#sA.log+1]=e else sB.log[#sB.log+1]=e end
        end
    end
    local cA,cB={}, {}
    for _,c in ipairs(A) do local rm=tostring(c.remote);cA[rm]=(cA[rm] or 0)+1 end
    for _,c in ipairs(B) do local rm=tostring(c.remote);cB[rm]=(cB[rm] or 0)+1 end
    local out,flag,statusByKey={}, {}, {}
    local names={}
    for n in pairs(KEYFN) do names[#names+1]=n end
    table.sort(names)
    local totalRules,totalRepro,totalBad=0,0,0
    for _,name in ipairs(names) do
        local fn=KEYFN[name]
        local okF,full=pcall(fn,calls,ST)
        local okA,ka=pcall(fn,A,sA)
        local okB,kb=pcall(fn,B,sB)
        local row={rules=0,reproduced=0,partial=0,notReproduced=0,undetermined=0}
        if okF and okA and okB then
            local seenA,seenB={}, {}
            for _,x in ipairs(ka) do seenA[x.key]=true end
            for _,x in ipairs(kb) do seenB[x.key]=true end
            for _,x in ipairs(full) do
                row.rules=row.rules+1
                local st
                if seenA[x.key] and seenB[x.key] then st="reproduced"
                elseif (cA[x.remote] or 0)<6 or (cB[x.remote] or 0)<6 then st="undetermined"
                elseif seenA[x.key] or seenB[x.key] then st="partial"
                else st="not_reproduced" end
                statusByKey[x.key]=st
                if st=="reproduced" then row.reproduced=row.reproduced+1
                elseif st=="partial" then row.partial=row.partial+1
                elseif st=="undetermined" then row.undetermined=row.undetermined+1
                else row.notReproduced=row.notReproduced+1;if #flag<8 then flag[#flag+1]={analyzer=name,key=x.key} end end
            end
        else row.error=true end
        totalRules=totalRules+row.rules;totalRepro=totalRepro+row.reproduced;totalBad=totalBad+row.notReproduced
        out[name]=row
    end
    local decided=0
    for _,r in pairs(out) do decided=decided+r.reproduced+r.partial+r.notReproduced end
    local verdict="UNDETERMINED"
    if decided>0 then
        local share=totalRepro/decided
        verdict=share>=0.7 and "VALIDATED" or (share>=0.4 and "MIXED" or "UNSTABLE")
    end
    return {status="OBSERVED_VALIDATION",calls=#list,splitClock=r2(cut),firstHalf=#A,secondHalf=#B,analyzers=out,rules=totalRules,reproduced=totalRepro,notReproduced=totalBad,verdict=verdict,flagged=flag,byKey=statusByKey,
        note="Tái lập = quy tắc xuất hiện độc lập ở cả nửa đầu và nửa sau dữ liệu. 'Chưa đủ' = một nửa có <6 lần gọi của remote đó."}
end
-- gan ket qua tai lap vao tung quy tac (tranh suy luan sai khi trinh bay)
function IN.annotateRules(beh,seq,val)
    if type(val)~="table" or type(val.byKey)~="table" then return end
    for _,r in ipairs(beh and beh.rules or {}) do r.validation=val.byKey[r.key2] end
    for _,p in ipairs(seq and seq.preconditions or {}) do p.validation=val.byKey["pre|"..p.remote.."|"..p.requires] end
end
-- bo phan tich moi cung nam trong Replay: doi thuat toan se bi phat hien tren cung bo du lieu
if RUM.Replay and RUM.Replay.ANALYZERS then
    local A=RUM.Replay.ANALYZERS
    for _,nm in ipairs({"attribution","sequences","behavior"}) do
        A[#A+1]={name=nm,version="1.0",fn=function(ds) local o={} for _,x in ipairs(KEYFN[nm](ds.calls,ds.ST)) do o[#o+1]=x.key end return o end}
    end
end
end

RUM.Tests.add("intel.behavior: cooldown + dieu kien state + tham so, kem p hoan vi; khong bao quy tac khi nhan ngau nhien",function()
    local calls={}
    local t,ci=0,0
    for cyc=1,12 do
        for step=0,2 do
            ci=ci+1
            local ok=step==0
            calls[#calls+1]={callIndex=ci,remote="G.Claim",observed=true,clock=t+step*4,outcome=ok and "state_changed" or "no_change",stateDiff={}}
        end
        t=t+12
    end
    local r=IN.behavior(calls,nil,nil)
    local cd
    for _,x in ipairs(r.rules) do if x.kind=="cooldown" and x.remote=="G.Claim" then cd=x end end
    if not cd or cd.seconds<8 or cd.seconds>12 or cd.accuracy<0.99 or cd.p>0.1 then return false,"cooldown "..tostring(cd and cd.seconds) end
    local c2={}
    for i=1,16 do
        local coins=(i%2==0) and 150+i or 20+i
        c2[#c2+1]={callIndex=i,remote="G.Buy",observed=true,clock=i*7.3+(i%3)*2.1,outcome=coins>=100 and "state_changed" or "failure_message",preState={Coins=coins},stateDiff={},args={argc=1,values={["1"]=(coins>=100) and "sword" or "axe"}}}
    end
    local r2_=IN.behavior(c2,nil,nil)
    local st,av
    for _,x in ipairs(r2_.rules) do if x.kind=="state" and x.key=="Coins" then st=x end if x.kind=="arg_value" then av=x end end
    if not st or st.dir~=">=" or st.threshold<40 or st.threshold>150 then return false,"state" end
    if not av then return false,"tham so" end
    local c3={}
    local seed=7
    for i=1,20 do seed=(seed*48271)%2147483647 c3[#c3+1]={callIndex=i,remote="G.Rnd",observed=true,clock=i*5,outcome=(seed%2==0) and "state_changed" or "no_change",preState={X=(seed%97)},stateDiff={}} end
    return #IN.behavior(c3,nil,nil).rules==0,"nhan ngau nhien khong duoc co quy tac"
end)
RUM.Tests.add("intel.sequences: chuoi 3 buoc, nhip deu, tien quyet, thu tu, tac nhan kich hoat",function()
    local calls,ci={}, 0
    local function add(rm,t,out,trig) ci=ci+1 calls[#calls+1]={callIndex=ci,remote=rm,observed=true,clock=t,outcome=out,trigger=trig,stateDiff={}} end
    for i=1,6 do
        local t=i*30
        add("G.A",t,"state_changed",{kind="click",label="Btn",ageSeconds=0.3})
        add("G.B",t+1,"state_changed")
        add("G.C",t+2,"no_change")
    end
    for i=1,4 do add("G.B",1000+i*40,"no_change") end
    local r=IN.sequences(calls,nil)
    local f=r.frequent[1]
    if not f or f.sequence~="A→B→C" or f.count~=6 or not f.regular then return false,"chuoi "..tostring(f and f.sequence) end
    local p=r.preconditions[1]
    if not p or p.remote~="G.B" or p.requires~="G.A" or p.lift<0.9 then return false,"tien quyet" end
    local o
    for _,x in ipairs(r.orderings) do if x.remote=="G.C" and x.after=="G.B" then o=x end end
    if not o then return false,"thu tu" end
    return r.triggers[1] and r.triggers[1].remote=="G.A" and r.triggers[1].ageMedian==0.3,"tac nhan"
end)
RUM.Tests.add("intel.attribution: doc quyen / mo ho / khong thuoc ai, do tre, huong thay doi",function()
    local calls={
        {callIndex=1,remote="G.Buy",observed=true,clock=10,stateDiff={Coins={before=100,after=90}}},
        {callIndex=2,remote="G.Buy",observed=true,clock=20,stateDiff={Coins={before=90,after=80}}},
        {callIndex=3,remote="G.Buy",observed=true,clock=30,stateDiff={Coins={before=80,after=70}}},
        {callIndex=4,remote="G.Ping",observed=true,clock=40,stateDiff={}},
        {callIndex=5,remote="G.Sell",observed=true,clock=40.5,stateDiff={}},
    }
    local ST={log={{c=10.4,k="Coins",from=100,to=90},{c=20.4,k="Coins",from=90,to=80},{c=30.4,k="Coins",from=80,to=70},{c=41,k="Mystery",from=0,to=1},{c=90,k="Coins",from=70,to=60}}}
    local r=IN.attribution(calls,ST,{window=2})
    local e=r.edges[1]
    if not e or e.remote~="G.Buy" or e.key~="Coins" or e.exclusive~=3 or e.confirmed~=3 or e.strength~="strong" then return false,"doc quyen" end
    if e.delta.direction~="decrease" or not e.delta.constant or e.lag.median~=0.4 then return false,"huong/tre" end
    return r.ambiguous==1 and r.unattributed==1 and r.unattributedKeys[1].key=="Coins","mo ho/ngoai"
end)
RUM.Tests.add("intel.validate: quy tac xuat hien o ca hai nua thoi gian = tai lap; du lieu it = khong ket luan; nhat ky Remote Pro day du",function()
    local calls,ci={}, 0
    local t=0
    for cyc=1,40 do
        for step=0,2 do
            ci=ci+1
            calls[#calls+1]={callIndex=ci,remote="G.Claim",method="FireServer",observed=true,clock=t+step*4,outcome=step==0 and "state_changed" or "no_change",stateDiff={},
                argsText="x",args={argc=1,values={["1"]=(ci%7==0) and "s" or 5}},retText=(step==0) and "ok" or nil,trigger=(step==0) and {kind="click",label="Claim",ageSeconds=0.2} or nil}
        end
        t=t+12
    end
    local v=IN.validate(calls,nil,nil)
    if v.status~="OBSERVED_VALIDATION" or v.analyzers.behavior.reproduced<1 or v.verdict=="UNSTABLE" then return false,"tai lap "..tostring(v.verdict) end
    if IN.validate({{remote="A",clock=1}},nil,nil).status~="TOO_FEW" then return false,"it du lieu" end
    local lg=IN.remoteLog(calls,{limit=5})
    if lg.total~=120 or #lg.events~=5 or lg.completeness.args~=1 or lg.completeness.ret~=0.33 or #lg.paramDrift~=1 or lg.paramDrift[1].pos~=1 then return false,"nhat ky" end
    local beh=IN.behavior(calls,nil,nil)
    IN.annotateRules(beh,nil,v)
    local okAnn=false
    for _,r in ipairs(beh.rules) do if r.validation=="reproduced" then okAnn=true end end
    local hasA=false
    for _,a in ipairs(RUM.Replay.ANALYZERS) do if a.name=="behavior" then hasA=true end end
    return okAnn and hasA,"gan nhan / replay"
end)

-- ---------- 14) Remote Pro V10.7: tuong thich executor / do day du thu thap / soi tham so sau / dong thoi gian Remote->State->ket qua ----------
-- Tuong thich executor: tu bang kha nang (env) do lop thu thap bao cao; khong goi API executor o day (de kiem thu duoc)
function IN.compat(env)
    env=type(env)=="table" and env or {}
    local F={}
    local function add(id,status,detail,needs)
        F[#F+1]={id=id,status=status,detail=detail,needs=needs}
    end
    local hasHook=env.hookmetamethod==true and env.getnamecallmethod==true
    if hasHook then add("outgoing_capture","supported","Ghi được FireServer/InvokeServer qua hook __namecall.",{"hookmetamethod","getnamecallmethod"})
    else add("outgoing_capture","unsupported","Không ghi được client→server (thiếu hookmetamethod hoặc getnamecallmethod); chỉ còn OnClientEvent.",{"hookmetamethod","getnamecallmethod"}) end
    add("incoming_capture","supported","OnClientEvent ghi qua kết nối sự kiện, không cần API executor.",{})
    if hasHook then
        if env.newcclosure==true then add("hook_stability","supported","Hook được bọc newcclosure (ổn định hơn, khó bị phát hiện hơn).",{"newcclosure"})
        else add("hook_stability","degraded","Thiếu newcclosure: hook là hàm Lua thường, có thể bị lỗi hoặc bị game phát hiện.",{"newcclosure"}) end
        if env.checkcaller==true then add("own_call_filter","supported","Lọc lần gọi do chính executor tạo ra (checkcaller).",{"checkcaller"})
        else add("own_call_filter","degraded","Thiếu checkcaller: lần gọi của executor/script chạy bởi người dùng có thể bị ghi lẫn vào dữ liệu game.",{"checkcaller"}) end
        if env.setnamecallmethod==true then add("invoke_passthrough","supported","Khôi phục tên phương thức trước khi gọi lại hàm gốc.",{"setnamecallmethod"})
        else add("invoke_passthrough","degraded","Thiếu setnamecallmethod: gọi lại hàm gốc có thể sai phương thức trên một số executor.",{"setnamecallmethod"}) end
    end
    if env.writefile==true and env.appendfile==true then add("raw_log_to_disk","supported","Ghi dữ liệu gốc ra tệp theo lô (không mất khi vượt bộ đệm trong RAM).",{"writefile","appendfile"})
    else add("raw_log_to_disk","unsupported","Thiếu writefile/appendfile: dữ liệu gốc chỉ nằm trong RAM, vượt giới hạn là mất.",{"writefile","appendfile"}) end
    if env.readfile==true and env.isfile==true then add("file_verify","supported","Có thể đọc lại tệp để kiểm tra.",{"readfile","isfile"})
    else add("file_verify","degraded","Không đọc lại được tệp để xác minh ghi thành công.",{"readfile","isfile"}) end
    if env.getconnections==true then add("connection_count","supported","Đếm được kết nối khác trên OnClientEvent (nhận biết script nghe remote).",{"getconnections"})
    else add("connection_count","degraded","Thiếu getconnections: không biết script nào khác đang nghe remote.",{"getconnections"}) end
    if hasHook then
        if env.hookfunction==true then add("direct_call_capture","supported","Hook thêm hàm FireServer/InvokeServer: bắt cả remote.FireServer(remote,...) và hàm đã tách; chống ghi trùng với namecall.",{"hookfunction"})
        else add("direct_call_capture","degraded","Thiếu hookfunction: lời gọi trực tiếp remote.FireServer(remote,...) hoặc hàm đã tách không được ghi.",{"hookfunction"}) end
    end
    add("bypass_paths","not_covered","Vẫn có thể không thấy: lời gọi từ luồng/closure đã lấy trước khi hook cài, remote tạo bằng cách khác, hoặc cơ chế gửi không qua RemoteEvent/RemoteFunction.",{})
    local score,total=0,0
    for _,f in ipairs(F) do
        if f.status~="not_covered" then
            total=total+1
            if f.status=="supported" then score=score+1 elseif f.status=="degraded" then score=score+0.5 end
        end
    end
    local grade=(not hasHook) and "LIMITED" or ((score/total>=0.85) and "FULL" or "PARTIAL")
    local missing={}
    for _,f in ipairs(F) do
        if f.status=="unsupported" or f.status=="degraded" then for _,n in ipairs(f.needs or {}) do if env[n]~=true then missing[#missing+1]=n end end end
    end
    local seen,uniq={}, {}
    for _,n in ipairs(missing) do if not seen[n] then seen[n]=true;uniq[#uniq+1]=n end end
    table.sort(uniq)
    return {executor=env.executor,version=env.executorVersion,grade=grade,features=F,missing=uniq}
end

-- Do day du thu thap: su kien hook nhin thay -> ghi RAM -> ghi dia -> quan sat duoc; moi cho mat/bo qua co nguyen nhan
function IN.captureCoverage(rep,calls)
    if type(rep)~="table" then return {status="UNAVAILABLE",reason="no_capture_report"} end
    local cp=type(rep.capture)=="table" and rep.capture or {}
    local sp=type(rep.spill)=="table" and rep.spill or {}
    local cm=type(rep.comm)=="table" and rep.comm or {}
    local ml=type(rep.modlog)=="table" and rep.modlog or {}
    local hookOk=tostring(rep.hook or ""):find("^hookmetamethod")~=nil
    local directOk=tostring(rep.directHook or ""):find("^hookfunction:")~=nil
    local entered,recorded,errs=cp.hookEntered or 0,cp.recorded or 0,cp.recordErrors or 0
    local unaccounted=math.max(0,entered-recorded-errs-(cp.noRemote or 0)-(cp.notAlive or 0))
    local total,observed=0,0
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            total=total+1
            if c.observed==true then observed=observed+1 end
        end
    end
    local reasons={}
    local function why(code,n,detail) if n and n>0 then reasons[#reasons+1]={code=code,count=n,detail=detail} end end
    why("own_call_filtered",cp.skipChecker,"Lần gọi do executor tạo (checkcaller) — loại có chủ đích.")
    why("remote_not_registered",cp.noRemote,"Không đăng ký được remote (vượt giới hạn số remote hoặc đường dẫn lỗi).")
    why("record_error",errs,"Hàm ghi bị lỗi khi xử lý lần gọi.")
    why("raw_memory_full",cp.rawCapDrops,"Bộ nhớ RAM cho dữ liệu thô đầy: lần gọi không vào phân tích (còn trên đĩa nếu ghi đĩa bật).")
    why("incoming_memory_full",cm.rawInDropped,"Bộ nhớ sự kiện server→client đầy.")
    why("event_buffer_full",cm.dropped,"Bộ đệm sự kiện đầy.")
    why("observation_skipped",cm.unobserved,"Không đo được kết quả (đang quan sát quá nhiều lần gọi cùng lúc).")
    why("spill_queue_full",sp.queueDropped,"Hàng đợi ghi đĩa đầy.")
    why("spill_encode_failed",sp.encodeFail,"Không mã hóa được bản ghi để ghi đĩa.")
    why("spill_after_disabled",sp.lostAfterDisable,"Ghi đĩa đã bị tắt do lỗi liên tiếp.")
    why("module_log_full",ml.dropped,"Nhật ký module Remotes đầy.")
    table.sort(reasons,function(a,b) if a.count~=b.count then return a.count>b.count end return a.code<b.code end)
    local ver=type(rep.verify)=='table' and rep.verify or nil
    local lossless=ver~=nil and ver.status=='VERIFIED' and sp.enabled==true and (sp.queueDropped or 0)==0 and (sp.encodeFail or 0)==0 and (sp.lostAfterDisable or 0)==0 and errs==0 and (cp.noRemote or 0)==0
    local issues={}
    local function issue(code,sev,detail,action) issues[#issues+1]={code=code,severity=sev,detail=detail,action=action} end
    if not hookOk then issue("no_outgoing_hook","high","Không có hook client→server hoạt động: dữ liệu chủ yếu là server→client.","Dùng executor hỗ trợ hookmetamethod/getnamecallmethod.") end
    if hookOk and cp.hookVerified==false then issue("hook_not_verified","high","Hook đã cài nhưng thăm dò namecall không thấy chạy.","Khởi động lại script; kiểm tra executor có chặn hookmetamethod.") end
    if hookOk and not directOk then issue("direct_calls_not_covered","low","Hook lời gọi trực tiếp (hookfunction) không hoạt động: remote.FireServer(remote,...) không được ghi.","Dùng executor có hookfunction, hoặc coi số liệu là thiếu phần gọi trực tiếp.") end
    if errs>0 then issue("record_errors","high",("%d lần ghi bị lỗi (%s)."):format(errs,tostring(cp.lastError or "?")),"Gửi log lỗi để chỉnh bộ ghi.") end
    if unaccounted>5 then issue("unaccounted_events","medium",("%d sự kiện hook thấy nhưng chưa thấy ghi/lỗi (có thể còn trong hàng đợi defer)."):format(unaccounted),"Chờ vài giây rồi phân tích lại.") end
    if (cp.rawCapDrops or 0)>0 and not lossless then issue("data_lost","high",("%d lần gọi vượt bộ nhớ và không có bản ghi đĩa đầy đủ."):format(cp.rawCapDrops),"Bật ghi đĩa (cần writefile/appendfile) hoặc REC ngắn hơn.") end
    if (cp.rawCapDrops or 0)>0 and lossless then issue("memory_overflow_on_disk","low",("%d lần gọi vượt bộ nhớ nhưng đã nằm trong tệp dữ liệu gốc."):format(cp.rawCapDrops),"Phân tích ngoại tuyến từ tệp .jsonl nếu cần đủ.") end
    if sp.enabled~=true and sp.disabledReason then issue("raw_log_off","medium","Ghi dữ liệu gốc ra đĩa không hoạt động: "..tostring(sp.disabledReason)..".","Kiểm tra quyền ghi tệp của executor.") end
    if ver and (ver.status=="INCOMPLETE" or ver.status=="UNVERIFIED") then issue("recording_not_verified",ver.status=="INCOMPLETE" and "high" or "medium","Ghi dữ liệu "..ver.status..": "..tostring(ver.reasons and ver.reasons[1] and ver.reasons[1].detail or "?"),"Xem mục Verified Recording; ghi lại nếu cần dữ liệu đủ.") end
    if (sp.failures or 0)>0 then issue("spill_write_failures","medium",("%d lần ghi lô thất bại."):format(sp.failures),"Kiểm tra dung lượng/quyền ghi.") end
    local obsShare=total>0 and r2(observed/total) or nil
    if obsShare and total>=10 and obsShare<0.5 then issue("low_observation","medium",("Chỉ %d%% lần gọi đo được kết quả."):format(math.floor(obsShare*100)),"Thao tác chậm hơn hoặc tách từng hành động khi REC.") end
    local level="HIGH"
    local hi,me=0,0
    for _,i in ipairs(issues) do if i.severity=="high" then hi=hi+1 elseif i.severity=="medium" then me=me+1 end end
    if hi>0 then level="LOW" elseif me>0 then level="MEDIUM" end
    return {status="OBSERVED_CAPTURE",level=level,lossless=lossless,verified=(ver~=nil and ver.status=="VERIFIED") or false,verification=ver and {status=ver.status,reasons=cap(ver.reasons or {},4)} or nil,hook=rep.hook,hookVerified=cp.hookVerified,
        flow={directSeen=cp.directEntered or 0,directHook=rep.directHook,hookSeen=entered,recorded=recorded,errors=errs,unaccounted=unaccounted,rawInMemory=cm.rawCalls,rawMemoryCap=cm.rawCap,writtenToDisk=sp.written,pendingOnDisk=sp.pending,callsAnalyzed=total,callsObserved=observed},
        observedShare=obsShare,disk={enabled=sp.enabled==true,file=sp.file,written=sp.written,pending=sp.pending,failures=sp.failures,batches=sp.batches,reason=sp.disabledReason},
        reasons=cap(reasons,8),issues=cap(issues,6),compat=IN.compat(rep.env),
        note="Chỉ đếm các lần gọi mà hook nhìn thấy; lời gọi không đi qua hook (xem bypass_paths) không có trong số liệu."}
end

-- Soi tham so sau: duyet cau truc tham so/ket qua da ma hoa (mang, bang long nhau, kieu dac biet) theo duong dan
function IN.argumentSchema(calls,opts)
    opts=opts or {}
    local maxRemotes=opts.maxRemotes or 8
    local by,order={}, {}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            local rm=tostring(c.remote)
            local l=by[rm]
            if not l then l={};by[rm]=l;order[#order+1]=rm end
            l[#l+1]=c
        end
    end
    table.sort(order,function(a,b) if #by[a]~=#by[b] then return #by[a]>#by[b] end return a<b end)
    local function tname(v)
        if type(v)=="table" then
            if v._t=="array" then return "array" end
            if v._t=="table" then return "table" end
            return tostring(v._t or "table")
        end
        if type(v)=="number" and v~=v then return "nan" end
        if type(v)=="number" and (v==math.huge or v==-math.huge) then return "inf" end
        return type(v)
    end
    local function walk(acc,path,v,depth)
        local p=acc[path]
        if not p then p={types={},n=0,distinct={},nd=0,examples={}};acc[path]=p end
        p.n=p.n+1
        local t=tname(v)
        p.types[t]=(p.types[t] or 0)+1
        if type(v)=="number" and v==v then
            if not p.min or v<p.min then p.min=v end
            if not p.max or v>p.max then p.max=v end
        end
        if type(v)=="string" then
            if not p.lenMax or #v>p.lenMax then p.lenMax=#v end
        end
        if type(v)=="table" and v.fullLength then p.truncated=(p.truncated or 0)+1 end
        if type(v)~="table" then
            local s=tostring(v)
            if not p.distinct[s] and p.nd<30 then p.distinct[s]=true;p.nd=p.nd+1;if #p.examples<3 then p.examples[#p.examples+1]=s:sub(1,20) end end
        end
        if depth>=3 then return end
        if type(v)=="table" and v._t=="array" and type(v.items)=="table" then
            p.lenMin=math.min(p.lenMin or math.huge,v.length or #v.items)
            p.lenMaxArr=math.max(p.lenMaxArr or 0,v.length or #v.items)
            for i=1,math.min(3,#v.items) do walk(acc,path.."[]",v.items[i],depth+1) end
        elseif type(v)=="table" and v._t=="table" and type(v.fields)=="table" then
            for k,val in pairs(v.fields) do walk(acc,path.."."..tostring(k),val,depth+1) end
        end
    end
    local function summarize(acc,nCalls,limit)
        local list={}
        for path,p in pairs(acc) do
            local ty={}
            for t,cn in pairs(p.types) do ty[#ty+1]=t.."×"..cn end
            table.sort(ty)
            local mixed=0 for _ in pairs(p.types) do mixed=mixed+1 end
            list[#list+1]={path=path,types=table.concat(ty,","),mixed=mixed>1 or nil,presence=r2(math.min(1,p.n/math.max(1,nCalls))),optional=(p.n<nCalls) or nil,min=p.min,max=p.max,lenMax=p.lenMax,
                lenMin=(p.lenMin and p.lenMin~=math.huge) and p.lenMin or nil,arrayMax=p.lenMaxArr,distinct=p.nd,constant=(p.nd==1 and p.n>1) or nil,examples=p.examples,truncated=p.truncated}
        end
        table.sort(list,function(a,b) return a.path<b.path end)
        return cap(list,limit)
    end
    local out={}
    for i=1,math.min(maxRemotes,#order) do
        local rm=order[i]
        local l=by[rm]
        local ain,rin={}, {}
        local nArgs,nRet,argc={}, 0,{}
        for _,c in ipairs(l) do
            if type(c.args)=="table" and type(c.args.values)=="table" then
                nArgs[#nArgs+1]=c
                argc[tostring(c.args.argc)]=(argc[tostring(c.args.argc)] or 0)+1
                for pos,v in pairs(c.args.values) do walk(ain,"#"..tostring(pos),v,0) end
            end
            if type(c.ret)=="table" and type(c.ret.values)=="table" then
                nRet=nRet+1
                for pos,v in pairs(c.ret.values) do walk(rin,"ret#"..tostring(pos),v,0) end
            end
        end
        local errs={}
        for _,c in ipairs(l) do
            for _,nt in ipairs(type(c.notices)=="table" and c.notices or {}) do
                if type(nt)=="table" and nt.kind=="failure" and nt.text then
                    local t=tostring(nt.text):sub(1,40)
                    errs[t]=(errs[t] or 0)+1
                end
            end
        end
        local el={}
        for t,n in pairs(errs) do el[#el+1]={text=t,count=n} end
        table.sort(el,function(a,b) if a.count~=b.count then return a.count>b.count end return a.text<b.text end)
        local ac={}
        for k,n in pairs(argc) do ac[#ac+1]=k.." tham số ×"..n end
        table.sort(ac)
        out[rm]={calls=#l,withArgs=#nArgs,withReturn=nRet,argCounts=ac,args=summarize(ain,#nArgs,14),returns=summarize(rin,nRet,6),errors=cap(el,4)}
    end
    return out
end

-- Dong thoi gian Remote -> State -> ket qua gameplay (thong bao thuong / loi), gan co che; state ngoai moi cua so goi la mo coi
function IN.remoteTimeline(calls,ST,mechs,opts)
    opts=opts or {}
    local limit=opts.limit or 60
    local sysOf={}
    for _,m in ipairs(mechs or {}) do
        if type(m)=="table" and m.system then for _,p in ipairs(m.remotes or {}) do sysOf[tostring(p)]=tostring(m.system) end end
    end
    local obs=sortedObserved(calls)
    local entries,intervals={}, {}
    local withState,withResult=0,0
    for _,c in ipairs(obs) do
        local diff={}
        if type(c.stateDiff)=="table" then
            local ks={}
            for k in pairs(c.stateDiff) do ks[#ks+1]=k end
            table.sort(ks)
            for _,k in ipairs(ks) do
                local d=c.stateDiff[k]
                if type(d)=="table" and #diff<4 then diff[#diff+1]=tostring(k)..": "..tostring(d.before).."→"..tostring(d.after) end
            end
        end
        local res={}
        for _,nt in ipairs(type(c.notices)=="table" and c.notices or {}) do
            if type(nt)=="table" and nt.kind and #res<2 then res[#res+1]={kind=nt.kind,text=tostring(nt.text):sub(1,50)} end
        end
        if #diff>0 then withState=withState+1 end
        if #res>0 then withResult=withResult+1 end
        entries[#entries+1]={k="call",t=r2(ck(c)),callIndex=c.callIndex,remote=tostring(c.remote),args=tostring(c.argsText or ""):sub(1,40),outcome=c.outcome,latency=c.latency,state=diff,results=res,system=sysOf[tostring(c.remote)]}
        intervals[#intervals+1]={ck(c),ck(c)+math.max(tonumber(c.window) or 2,tonumber(c.settle) or 0)}
    end
    table.sort(intervals,function(a,b) return a[1]<b[1] end)
    local merged={}
    for _,iv in ipairs(intervals) do
        local last=merged[#merged]
        if last and iv[1]<=last[2] then if iv[2]>last[2] then last[2]=iv[2] end else merged[#merged+1]={iv[1],iv[2]} end
    end
    local orphans=0
    local evs={}
    for _,e in ipairs(ST and ST.log or {}) do if type(e)=="table" and e.k and not e.ui then evs[#evs+1]=e end end
    table.sort(evs,function(a,b) return (tonumber(a.c) or 0)<(tonumber(b.c) or 0) end)
    local mi=1
    for _,e in ipairs(evs) do
        local t=tonumber(e.c) or 0
        while merged[mi] and merged[mi][2]<t do mi=mi+1 end
        if not (merged[mi] and merged[mi][1]<=t) then
            orphans=orphans+1
            entries[#entries+1]={k="state",t=r2(t),key=e.k,from=e.from,to=e.to,orphan=true}
        end
    end
    table.sort(entries,function(a,b) if a.t~=b.t then return a.t<b.t end return (a.callIndex or 0)<(b.callIndex or 0) end)
    local tail={}
    for i=math.max(1,#entries-limit+1),#entries do tail[#tail+1]=entries[i] end
    return {status="OBSERVED_TIMELINE_V2",entries=tail,total=#entries,calls=#obs,withStateChange=withState,withGameplayResult=withResult,orphanStateEvents=orphans,
        note="Liên kết theo thời gian trong cửa sổ quan sát; 'mồ côi' = đổi state không nằm trong cửa sổ của lần gọi nào."}
end

RUM.Tests.add("intel.ghi nhan remote goc: hook truc tiep + namecall, danh dau via, bao cao thieu hookfunction",function()
    local c=IN.compat({hookmetamethod=true,getnamecallmethod=true,hookfunction=true})
    local f={} for _,x in ipairs(c.features) do f[x.id]=x.status end
    local c2=IN.compat({hookmetamethod=true,getnamecallmethod=true})
    local f2={} for _,x in ipairs(c2.features) do f2[x.id]=x.status end
    if f.direct_call_capture~="supported" or f2.direct_call_capture~="degraded" then return false,"nang luc" end
    local rep={hook="hookmetamethod (x)",directHook="hookfunction: 3/3 ham",capture={hookEntered=10,recorded=10,directEntered=4,hookVerified=true},spill={enabled=true,written=10,pending=0},comm={rawCalls=10,rawCap=100},modlog={},env={hookmetamethod=true,getnamecallmethod=true,hookfunction=true}}
    local r=IN.captureCoverage(rep,{})
    local function has(rr,code) for _,i in ipairs(rr.issues) do if i.code==code then return true end end return false end
    if r.flow.directSeen~=4 or has(r,"direct_calls_not_covered") then return false,"co hook truc tiep" end
    rep.directHook="hookfunction loi: x"
    if not has(IN.captureCoverage(rep,{}),"direct_calls_not_covered") then return false,"thieu hook truc tiep phai bao" end
    local m=IN.diskMerge({},{{k="out",i=1,r="G.A",c=1,w="direct",a="x"}},nil)
    return m.calls[1].via=="direct","via tren dia"
end)
RUM.Tests.add("intel.executor compat: nang luc theo moi truong, hang FULL/PARTIAL/LIMITED, thieu gi",function()
    local full=IN.compat({hookmetamethod=true,hookfunction=true,getnamecallmethod=true,newcclosure=true,checkcaller=true,setnamecallmethod=true,writefile=true,appendfile=true,readfile=true,isfile=true,getconnections=true,executor="X"})
    if full.grade~="FULL" or #full.missing~=0 then return false,"full "..tostring(full.grade) end
    local part=IN.compat({hookmetamethod=true,getnamecallmethod=true,writefile=true,appendfile=true})
    if part.grade~="PARTIAL" and part.grade~="FULL" then return false,"partial" end
    local hasMiss=false for _,m in ipairs(part.missing) do if m=="checkcaller" then hasMiss=true end end
    if not hasMiss then return false,"thieu checkcaller" end
    local lim=IN.compat({})
    local f={}
    for _,x in ipairs(lim.features) do f[x.id]=x.status end
    return lim.grade=="LIMITED" and f.outgoing_capture=="unsupported" and f.raw_log_to_disk=="unsupported" and f.bypass_paths=="not_covered","limited"
end)
RUM.Tests.add("intel.do day du thu thap: luong hook->RAM->dia, nguyen nhan bo qua, lossless, muc do",function()
    local rep={hook="hookmetamethod (quan sat thu dong, khong gui lai)",capture={hookEntered=100,recorded=95,recordErrors=2,skipChecker=7,noRemote=1,rawCapDrops=30,hookVerified=true,lastError="boom"},
        spill={enabled=true,written=95,pending=0,failures=0,queueDropped=0,encodeFail=0,batches=3},comm={rawCalls=60,rawCap=60,rawInDropped=4,unobserved=10,dropped=0},modlog={dropped=0},env={hookmetamethod=true,getnamecallmethod=true}}
    local calls={}
    for i=1,20 do calls[#calls+1]={remote="G.A",observed=(i<=12)} end
    local r=IN.captureCoverage(rep,calls)
    if r.status~="OBSERVED_CAPTURE" or r.flow.hookSeen~=100 or r.flow.callsObserved~=12 or r.observedShare~=0.6 then return false,"luong" end
    local codes={}
    for _,x in ipairs(r.reasons) do codes[x.code]=x.count end
    if codes.raw_memory_full~=30 or codes.own_call_filtered~=7 or codes.record_error~=2 or codes.observation_skipped~=10 then return false,"nguyen nhan" end
    if r.lossless then return false,"co loi ghi => khong lossless" end
    if r.level~="LOW" then return false,"muc "..tostring(r.level) end
    rep.capture.recordErrors=0;rep.capture.noRemote=0;rep.capture.recorded=100
    local unv=IN.captureCoverage(rep,calls)
    if unv.lossless then return false,"chua xac minh => khong duoc bao lossless" end
    rep.verify={status="VERIFIED"}
    local ok=IN.captureCoverage(rep,calls)
    local mem
    for _,i in ipairs(ok.issues) do if i.code=="memory_overflow_on_disk" then mem=true end end
    if not ok.lossless or not mem or ok.level~="HIGH" then return false,"lossless "..tostring(ok.level) end
    rep.verify={status="INCOMPLETE",reasons={{code="pending",detail="con 3 ban ghi"}}}
    local inc=IN.captureCoverage(rep,calls)
    if inc.lossless or inc.level~="LOW" then return false,"INCOMPLETE => LOW, khong lossless" end
    rep.hook="unavailable: x"
    local no=IN.captureCoverage(rep,calls)
    return no.level=="LOW" and IN.captureCoverage(nil,nil).status=="UNAVAILABLE","khong hook"
end)
RUM.Tests.add("intel.soi tham so sau: bang long nhau, mang, tuy chon, kieu lan, bi cat, ket qua tra ve",function()
    local calls={}
    for i=1,4 do
        calls[#calls+1]={remote="G.Buy",args={argc=2,values={["1"]="sword",["2"]={_t="table",fields={id=i,opts=(i<=2) and {_t="array",length=2,items={1,2}} or nil,name=(i==4) and 5 or "n"..i}}}},
            ret={argc=1,values={["1"]=true}},notices={{kind="failure",text="Not enough"}}}
    end
    local r=IN.argumentSchema(calls,nil)["G.Buy"]
    local by={}
    for _,p in ipairs(r.args) do by[p.path]=p end
    if r.calls~=4 or r.withArgs~=4 or by["#1"].constant~=true or by["#2.id"].min~=1 or by["#2.id"].max~=4 then return false,"co ban" end
    if not by["#2.opts"] or by["#2.opts"].presence~=0.5 or not by["#2.opts"].optional then return false,"tuy chon" end
    if not by["#2.opts[]"] or by["#2.opts[]"].min~=1 then return false,"mang" end
    if not by["#2.name"].mixed then return false,"kieu lan" end
    return r.returns[1].path=="ret#1" and r.returns[1].types=="boolean×4" and r.errors[1].count==4,"tra ve"
end)
RUM.Tests.add("intel.dong thoi gian Remote->State->ket qua: gan co che, ket qua gameplay, state mo coi",function()
    local calls={
        {callIndex=1,remote="G.Buy",observed=true,clock=10,argsText="sword",outcome="state_changed",window=2,stateDiff={Coins={before=100,after=90}},notices={{kind="reward",text="+1 Sword"}}},
        {callIndex=2,remote="G.Buy",observed=true,clock=20,argsText="axe",outcome="failure_message",window=2,stateDiff={},notices={{kind="failure",text="Not enough"}}},
    }
    local ST={log={{c=10.5,k="Coins",from=100,to=90},{c=60,k="Timer",from=1,to=2}}}
    local r=IN.remoteTimeline(calls,ST,{{system="Shop",remotes={"G.Buy"}}},{limit=10})
    if r.calls~=2 or r.withStateChange~=1 or r.withGameplayResult~=2 or r.orphanStateEvents~=1 then return false,"dem" end
    local e=r.entries[1]
    if e.system~="Shop" or e.state[1]~="Coins: 100→90" or e.results[1].kind~="reward" then return false,"lien ket" end
    local last=r.entries[#r.entries]
    return last.k=="state" and last.orphan==true and last.key=="Timer","mo coi"
end)

-- ---------- 15) Disk-to-Analysis / Schema Evolution / Smart Correlation / Spy Viewer / Coverage Advisor (V10.11) ----------
IN.diskLast=nil
-- Disk-to-Analysis: ghep ban ghi tren dia voi du lieu RAM theo ma su kien (seq), loai trung, giu lai ban ghi chi co tren dia (ca goi ra lan server->client)
local function recFidelity(r)
    if type(r.xf)=="table" then return r.xf.truncated and "truncated" or "full" end
    if type(r.x)~="table" then return "none" end
    return r.x.lossy and "bounded" or "complete"
end
IN.recFidelity=recFidelity
function IN.diskMerge(ram,records,opts)
    opts=opts or {}
    local maxKeep=opts.maxKeep or 150000
    local ramSeq,ramN,ramWith={}, 0,0
    for _,c in ipairs(ram or {}) do
        if type(c)=="table" then
            ramN=ramN+1
            if c.seq~=nil then ramSeq[c.seq]=true;ramWith=ramWith+1 end
        end
    end
    local ramInSeq,ramInN={}, 0
    for _,e in ipairs(opts.ramIncoming or {}) do
        if type(e)=="table" then ramInN=ramInN+1;if e.seq~=nil then ramInSeq[e.seq]=true end end
    end
    local st={ram=ramN,ramWithSeq=ramWith,diskOut=0,diskIn=0,matched=0,diskOnly=0,dupDropped=0,orderViolations=0,missingSeq=0,ramOnly=0,truncated=0,ramWithoutSeq=ramN-ramWith,
        ramIncoming=ramInN,inMatched=0,inDiskOnly=0,inDupDropped=0,inOrderViolations=0,inMissingSeq=0,inNoSeq=0,inTruncated=0,maxKeep=maxKeep,
        fidelity={complete=0,full=0,truncated=0,bounded=0,none=0}}
    local seen,seenIn={}, {}
    local calls,incoming={}, {}
    local lastI,minI,maxI
    local lastIn,minIn,maxIn
    for _,r in ipairs(records or {}) do
        if type(r)=="table" then
            if r.k=="out" and r.i~=nil then
                st.diskOut=st.diskOut+1
                if seen[r.i] then st.dupDropped=st.dupDropped+1
                else
                    seen[r.i]=true
                    local fid=recFidelity(r)
                    st.fidelity[fid]=(st.fidelity[fid] or 0)+1
                    if lastI and r.i<lastI then st.orderViolations=st.orderViolations+1 end
                    lastI=r.i
                    if not minI or r.i<minI then minI=r.i end
                    if not maxI or r.i>maxI then maxI=r.i end
                    if ramSeq[r.i] then st.matched=st.matched+1
                    else
                        st.diskOnly=st.diskOnly+1
                        if #calls<maxKeep then
                            local trg
                            if type(r.g)=="string" then
                                local k,l=r.g:match("^([^:]*):(.*)$")
                                trg={kind=k or r.g,label=l}
                            end
                            calls[#calls+1]={remote=tostring(r.r),className=r.cl,method=r.m,clock=tonumber(r.c) or tonumber(r.t) or 0,t=r.t,callIndex=1000000000+r.i,seq=r.i,scanId=r.u,invokeSeconds=tonumber(r.d),serverTime=tonumber(r.sv),
                                argsText=r.a,args=r.xf or (type(r.x)=="table" and r.x or nil),argsFidelity=fid,retText=r.v,ret=r.vxf or r.vx,observed=false,fromDisk=true,via=r.w,trigger=trg,caller=r.s and {script=tostring(r.s)} or nil}
                        else st.truncated=st.truncated+1 end
                    end
                end
            elseif r.k=="in" then
                st.diskIn=st.diskIn+1
                if r.i==nil then st.inNoSeq=st.inNoSeq+1
                elseif seenIn[r.i] then st.inDupDropped=st.inDupDropped+1
                else
                    seenIn[r.i]=true
                    do local fidI=recFidelity(r);st.fidelity[fidI]=(st.fidelity[fidI] or 0)+1 end
                    if lastIn and r.i<lastIn then st.inOrderViolations=st.inOrderViolations+1 end
                    lastIn=r.i
                    if not minIn or r.i<minIn then minIn=r.i end
                    if not maxIn or r.i>maxIn then maxIn=r.i end
                    if ramInSeq[r.i] then st.inMatched=st.inMatched+1
                    else
                        st.inDiskOnly=st.inDiskOnly+1
                        if #incoming<maxKeep then
                            incoming[#incoming+1]={seq=r.i,t=r.t,clock=tonumber(r.c),serverTime=tonumber(r.sv),method=r.m,ret=r.vxf or r.vx,remote=tostring(r.r),className=r.cl,argsText=r.a,args=r.xf or (type(r.x)=="table" and r.x or nil),argsFidelity=recFidelity(r),scanId=r.u,fromDisk=true}
                        else st.inTruncated=st.inTruncated+1 end
                    end
                end
            end
        end
    end
    for sq in pairs(ramSeq) do if not seen[sq] then st.ramOnly=st.ramOnly+1 end end
    if minI and maxI then
        local c=0 for _ in pairs(seen) do c=c+1 end
        st.missingSeq=(maxI-minI+1)-c
    end
    if minIn and maxIn then
        local c=0 for _ in pairs(seenIn) do c=c+1 end
        st.inMissingSeq=(maxIn-minIn+1)-c
    end
    st.coverageOfRam=ramWith>0 and r2(st.matched/ramWith) or nil
    return {calls=calls,incoming=incoming,stats=st}
end


-- Schema Evolution: thay doi cau truc tham so Remote giua cac phien (so voi so sach luu) va ngay trong phien (nua dau so voi nua sau)
local function schemaSigs(schema)
    local out={}
    for rm,sd in pairs(schema or {}) do
        local paths={}
        for _,p in ipairs(sd.args or {}) do
            local ts={}
            for t in tostring(p.types):gmatch("([^,×%d]+)") do ts[#ts+1]=t end
            table.sort(ts)
            paths[p.path]=table.concat(ts,"/").."|"..(p.optional and "opt" or "req")
        end
        local ac={}
        for _,s in ipairs(sd.argCounts or {}) do local n=tostring(s):match("^(%d+)");if n then ac[#ac+1]=n end end
        table.sort(ac)
        out[rm]={n=sd.withArgs or 0,paths=paths,argc=table.concat(ac,",")}
    end
    return out
end
local function schemaDiff(a,b,minN)
    local ev={}
    for rm,cur in pairs(b) do
        local old=a[rm]
        if old and cur.n>=minN and old.n>=minN then
            for p,sig in pairs(cur.paths) do
                local o=old.paths[p]
                if o==nil then ev[#ev+1]={remote=rm,path=p,change="added",after=sig}
                elseif o~=sig then
                    local ot,oq=o:match("^(.*)|(%a+)$")
                    local ct,cq=sig:match("^(.*)|(%a+)$")
                    ev[#ev+1]={remote=rm,path=p,change=(ot~=ct) and "type_changed" or "presence_changed",before=o,after=sig}
                end
            end
            for p,sig in pairs(old.paths) do if cur.paths[p]==nil then ev[#ev+1]={remote=rm,path=p,change="removed",before=sig} end end
            if cur.argc~=old.argc then ev[#ev+1]={remote=rm,path="(số tham số)",change="argc_changed",before=old.argc,after=cur.argc} end
        end
    end
    table.sort(ev,function(x,y) if x.remote~=y.remote then return x.remote<y.remote end if x.path~=y.path then return x.path<y.path end return x.change<y.change end)
    return ev
end
function IN.schemaEvolution(ledger,sid,ver,calls,schema)
    schema=schema or IN.argumentSchema(calls,{maxRemotes=12})
    local cur=schemaSigs(schema)
    local res={status="BASELINE",remotes=0}
    for _ in pairs(cur) do res.remotes=res.remotes+1 end
    -- trong phien: nua dau so voi nua sau theo thoi gian
    local list={}
    for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil and type(c.args)=="table" and (tonumber(c.clock) or tonumber(c.t)) then list[#list+1]=c end end
    table.sort(list,function(a,b) local x,y=ck(a),ck(b) if x~=y then return x<y end return (tostring(a.callIndex))<(tostring(b.callIndex)) end)
    local within={status="TOO_FEW",changes={},changeTotal=0}
    if #list>=12 then
        local h=math.floor(#list/2)
        local A,B={}, {}
        for i,c in ipairs(list) do if i<=h then A[#A+1]=c else B[#B+1]=c end end
        local ev=schemaDiff(schemaSigs(IN.argumentSchema(A,{maxRemotes=12})),schemaSigs(IN.argumentSchema(B,{maxRemotes=12})),3)
        within={status="OBSERVED",changes=cap(ev,10),changeTotal=#ev,splitAt=#A}
    end
    res.withinSession=within
    if type(ledger)=="table" then
        local oc=ledger.schemaCur
        if type(oc)=="table" and oc.sid~=sid then ledger.schemaPrev=oc end
        -- chi giu toi da 150 remote, moi remote toi da 14 duong dan
        local keep={}
        local names={}
        for rm in pairs(cur) do names[#names+1]=rm end
        table.sort(names)
        for i,rm in ipairs(names) do if i<=150 then keep[rm]=cur[rm] end end
        ledger.schemaCur={sid=sid,ver=ver,remotes=keep}
        local pv=ledger.schemaPrev
        if type(pv)=="table" and type(pv.remotes)=="table" then
            local ev=schemaDiff(pv.remotes,keep,3)
            res.status="OBSERVED_DIFF"
            res.previousSession=pv.sid;res.previousVersion=pv.ver
            res.versionChanged=(pv.ver~=nil and ver~=nil and pv.ver~=ver) or nil
            res.changes=cap(ev,12);res.changeTotal=#ev
            res.note=(pv.ver==ver) and "Cùng phiên bản game: khác biệt có thể do cách chơi khác nhau." or "Khác phiên bản game: khác biệt là ứng viên thay đổi cấu trúc tham số."
        else
            res.note="Phiên đầu tiên: đã lưu cấu trúc tham số làm mốc."
        end
    else
        res.status=(within.changeTotal>0) and "WITHIN_SESSION_ONLY" or "NO_LEDGER"
    end
    return res
end

-- Smart Correlation: hop nhat quy cho su kien, doi chung nen, tai lap, do tin cay du lieu thanh diem tin cay cuoi cho moi lien ket
function IN.smartCorrelation(att,causal,chains,validation,rel)
    local out={}
    if type(att)~="table" or type(att.edges)~="table" then return {status="NO_DATA",links={}} end
    local sysOf={}
    for _,c in ipairs(chains or {}) do sysOf[tostring(c.remoteId and c.remoteId:gsub("^R:","") or c.remote).."|"..tostring(c.key)]=c.system end
    local cz={}
    for _,x in ipairs(causal and causal.results or {}) do cz[tostring(x.remote).."|"..tostring(x.key)]=x.verdict end
    local lowRel=rel and rel.level=="LOW"
    for _,e in ipairs(att.edges) do
        local n=e.exclusive+e.ambiguous
        local precision=n>0 and e.exclusive/n or 0
        local confirmed=e.exclusive>0 and e.confirmed/e.exclusive or 0
        local cv=cz[e.remote.."|"..e.key]
        local rp=validation and validation.byKey and validation.byKey["attr|"..e.remote.."|"..e.key]
        local score=0.4*precision+0.3*confirmed
        local down={}
        if cv=="associated_beyond_background" then score=score+0.2
        elseif cv=="weak_association" then score=score+0.08
        elseif cv=="indistinguishable_from_background" then down[#down+1]="indistinguishable_from_background" end
        if rp=="reproduced" then score=score+0.1 elseif rp=="partial" then score=score+0.04
        elseif rp=="not_reproduced" then score=score-0.2;down[#down+1]="not_reproduced" end
        if precision<0.7 then down[#down+1]=("ambiguous_%d%%"):format(math.floor((1-precision)*100)) end
        if confirmed<0.5 then down[#down+1]="few_state_diff_confirmations" end
        score=math.max(0,math.min(1,score))
        local level=score>=0.75 and "HIGH" or (score>=0.5 and "MEDIUM" or "LOW")
        if e.exclusive<3 then
            down[#down+1]="few_events"
            if level=="HIGH" then level="MEDIUM" end
        end
        if lowRel then
            down[#down+1]="low_data_reliability"
            if level=="HIGH" then level="MEDIUM" end
        end
        out[#out+1]={remote=e.remote,key=e.key,system=sysOf[e.remote.."|"..e.key],score=r2(score),level=level,downgrades=down,
            evidence={exclusive=e.exclusive,confirmed=e.confirmed,ambiguous=e.ambiguous,lag=e.lag and e.lag.median,direction=e.delta and e.delta.direction,causal=cv,reproduced=rp}}
    end
    table.sort(out,function(a,b) if a.score~=b.score then return a.score>b.score end return a.remote..a.key<b.remote..b.key end)
    return {status="OBSERVED_LINKS",links=cap(out,10),total=#out,
        note="Điểm = độ độc quyền của remote (40%), diff state khớp (30%), đối chứng nền (+20%), tái lập hai nửa (+10%); bị hạ khi mơ hồ, ít sự kiện hoặc dữ liệu kém tin cậy."}
end

-- Advanced Spy Viewer: chi muc gon cua moi lan goi (RAM + dia) de tim kiem / loc / xem chi tiet o giao dien
function IN.spyIndex(calls,maxRows)
    maxRows=maxRows or 3000
    local list={}
    for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil then list[#list+1]=c end end
    table.sort(list,function(a,b) local x,y=ck(a),ck(b) if x~=y then return x<y end return tostring(a.callIndex)<tostring(b.callIndex) end)
    local rows={}
    for i=math.max(1,#list-maxRows+1),#list do
        local c=list[i]
        local diff={}
        if type(c.stateDiff)=="table" then
            local ks={}
            for k in pairs(c.stateDiff) do ks[#ks+1]=k end
            table.sort(ks)
            for _,k in ipairs(ks) do
                local d=c.stateDiff[k]
                if #diff<4 and type(d)=="table" then diff[#diff+1]=tostring(k)..": "..tostring(d.before).."→"..tostring(d.after) end
            end
        end
        local fail
        for _,nt in ipairs(type(c.notices)=="table" and c.notices or {}) do if type(nt)=="table" and nt.kind=="failure" then fail=tostring(nt.text):sub(1,60);break end end
        local trg
        if type(c.trigger)=="table" then trg=tostring(c.trigger.kind or "?")..":"..tostring(c.trigger.label or c.trigger.path or "?"):sub(1,24) end
        local cl
        if type(c.caller)=="table" then cl=tostring(c.caller.script or c.caller.source or "?"):sub(-30)..":"..tostring(c.caller.line or "?") end
        rows[#rows+1]={ci=c.callIndex,t=r2(ck(c)),remote=tostring(c.remote),m=c.method,a=tostring(c.argsText or ""):sub(1,200),r=c.retText and tostring(c.retText):sub(1,120) or nil,
            o=c.outcome,lat=c.latency,d=diff,f=fail,g=trg,s=cl,src=c.fromDisk and "disk" or "ram",obs=c.observed==true}
    end
    return rows
end
function IN.spyFilter(rows,query,limit)
    limit=limit or 12
    local f={text={}}
    for tok in tostring(query or ""):lower():gmatch("%S+") do
        local k,v=tok:match("^(%a+):(.+)$")
        if k=="remote" or k=="outcome" or k=="arg" or k=="ret" or k=="trig" or k=="caller" or k=="src" or k=="state" then f[k]=v
        elseif tok=="changed" or tok=="failed" or tok=="unobserved" then f[tok]=true
        else f.text[#f.text+1]=tok end
    end
    local out,total={}, 0
    for i=#rows,1,-1 do
        local r=rows[i]
        local ok=true
        if f.remote and not r.remote:lower():find(f.remote,1,true) then ok=false end
        if ok and f.outcome and not tostring(r.o):lower():find(f.outcome,1,true) then ok=false end
        if ok and f.arg and not r.a:lower():find(f.arg,1,true) then ok=false end
        if ok and f.ret and not tostring(r.r or ""):lower():find(f.ret,1,true) then ok=false end
        if ok and f.trig and not tostring(r.g or ""):lower():find(f.trig,1,true) then ok=false end
        if ok and f.caller and not tostring(r.s or ""):lower():find(f.caller,1,true) then ok=false end
        if ok and f.src and r.src~=f.src then ok=false end
        if ok and f.state then
            local hit=false
            for _,d in ipairs(r.d) do if d:lower():find(f.state,1,true) then hit=true end end
            ok=hit
        end
        if ok and f.changed and r.o~="state_changed" then ok=false end
        if ok and f.failed and not (r.f or r.o=="failure_message") then ok=false end
        if ok and f.unobserved and r.obs then ok=false end
        if ok and #f.text>0 then
            local hay=(r.remote.." "..r.a.." "..tostring(r.r or "").." "..tostring(r.o or "")):lower()
            for _,t in ipairs(f.text) do if not hay:find(t,1,true) then ok=false;break end end
        end
        if ok then
            total=total+1
            if #out<limit then out[#out+1]={index=i,row=r} end
        end
    end
    return out,total
end

-- Coverage Advisor: de xuat tinh huong gameplay can kiem thu them tu cac khoang trong da do duoc
function IN.advisor(inp)
    inp=inp or {}
    local sug={}
    local function add(p,target,scenario,reason) sug[#sug+1]={priority=p,target=target,scenario=scenario,reason=reason} end
    local by={}
    for _,c in ipairs(inp.calls or {}) do
        if type(c)=="table" and c.observed==true then
            local rm=tostring(c.remote)
            local x=by[rm]
            if not x then x={n=0,ok=0,fail=0,none=0};by[rm]=x end
            x.n=x.n+1
            if c.outcome=="state_changed" then x.ok=x.ok+1 elseif c.outcome=="failure_message" then x.fail=x.fail+1 else x.none=x.none+1 end
        end
    end
    local names={}
    for rm in pairs(by) do names[#names+1]=rm end
    table.sort(names,function(a,b) if by[a].n~=by[b].n then return by[a].n>by[b].n end return a<b end)
    for _,u in ipairs(inp.uncalled or {}) do
        if #sug<4 then add(1,tostring(u),"Thực hiện trong game hành động có liên quan đến remote này rồi REC lại.","Remote có trong kho nhưng chưa từng được gọi khi ghi.") end
    end
    for _,rm in ipairs(names) do
        local x=by[rm]
        if x.n<=2 then add(2,lastSeg(rm),("Lặp lại hành động của %s ít nhất 5 lần (thay đổi số lượng/vật phẩm)."):format(lastSeg(rm)),("Chỉ %d lần gọi quan sát được."):format(x.n))
        elseif x.n>=8 and x.fail==0 and x.none==0 then add(1,lastSeg(rm),("Thử %s khi KHÔNG đủ điều kiện (thiếu tiền, đang hồi chiêu, thiếu vật phẩm) để lộ điều kiện thất bại."):format(lastSeg(rm)),("%d/%d lần đều thành công: chưa có mẫu thất bại để so."):format(x.ok,x.n))
        elseif x.n>=8 and x.ok==0 then add(1,lastSeg(rm),("Tạo điều kiện đủ (có tiền/vật phẩm, hết hồi chiêu) rồi thử lại %s."):format(lastSeg(rm)),("%d lần gọi chưa lần nào đổi state: chưa có mẫu thành công."):format(x.n)) end
    end
    for rm,sd in pairs(inp.argSchema or {}) do
        local allConst=#(sd.args or {})>0
        for _,p in ipairs(sd.args or {}) do if not p.constant and (p.distinct or 0)>1 then allConst=false end end
        if allConst and (sd.calls or 0)>=5 then add(2,lastSeg(rm),("Đổi tham số của %s (số lượng, loại vật phẩm, mục tiêu) để thấy điều kiện phụ thuộc tham số."):format(lastSeg(rm)),"Mọi lần gọi dùng cùng một tham số.") end
    end
    local at=inp.attribution
    if at and at.status=="OBSERVED_ATTRIBUTION" then
        for i,u in ipairs(at.unattributedKeys or {}) do
            if i<=2 then add(2,u.key,("Thực hiện từng hành động riêng lẻ (mua, nhận thưởng, đánh quái…) và xem khóa %s có đổi không."):format(u.key),("%d/%d lần đổi không thuộc lần gọi nào: có thể do server tự cập nhật hoặc remote chưa hook."):format(u.events,u.of)) end
        end
        if at.events>=5 and at.ambiguous/at.events>0.3 then add(1,"nhiều remote cùng lúc","Làm từng hành động cách nhau trên 5 giây để tách tác động.",("%d%% sự kiện state mơ hồ (nhiều remote cùng cửa sổ)."):format(math.floor(at.ambiguous/at.events*100))) end
    end
    for _,l in ipairs(inp.smart and inp.smart.links or {}) do
        if l.level=="LOW" and #sug<14 then add(2,lastSeg(l.remote).."→"..l.key,("Lặp lại %s một mình, không làm hành động khác trong 5 giây, rồi xem %s."):format(lastSeg(l.remote),l.key),"Liên kết còn tin cậy thấp: "..table.concat(l.downgrades,", ")) end
    end
    for _,r in ipairs(inp.behavior and inp.behavior.rules or {}) do
        if (r.validation=="not_reproduced" or r.validation=="partial" or r.validation=="undetermined") and #sug<16 then
            add(2,lastSeg(r.remote),("Thu thêm ≥10 lần gọi %s trong nhiều điều kiện để xác nhận quy tắc: %s."):format(lastSeg(r.remote),tostring(r.cond or r.tag or r.key2 or "?")),"Quy tắc chưa tái lập ở cả hai nửa dữ liệu.")
        end
    end
    for _,p in ipairs(inp.sequences and inp.sequences.preconditions or {}) do
        add(2,lastSeg(p.remote),("Gọi %s KHÔNG có %s ngay trước (và có), mỗi trường hợp ≥5 lần, để xác nhận tiền quyết."):format(lastSeg(p.remote),lastSeg(p.requires)),"Tiền quyết mới chỉ là tương quan thời gian.")
    end
    local cp=inp.capture
    if cp and cp.observedShare and cp.observedShare<0.5 then add(1,"tốc độ thao tác","Thao tác chậm hơn, mỗi hành động cách nhau ≥3 giây.",("Chỉ %d%% lần gọi đo được kết quả."):format(math.floor(cp.observedShare*100))) end
    table.sort(sug,function(a,b) if a.priority~=b.priority then return a.priority<b.priority end if a.target~=b.target then return tostring(a.target)<tostring(b.target) end return a.scenario<b.scenario end)
    return {status="OBSERVED_ADVICE",suggestions=cap(sug,10),total=#sug,note="Gợi ý dựa trên khoảng trống dữ liệu đã đo; chỉ thực hiện trong môi trường được phép kiểm thử."}
end

RUM.Tests.add("intel.disk-to-analysis: ghep theo ma su kien, loai trung, giu ban ghi chi co tren dia, dem thieu/sai thu tu",function()
    local ram={{seq=1,remote="G.A",clock=1},{seq=2,remote="G.A",clock=2},{seq=9,remote="G.Z",clock=9}}
    local recs={
        {k="hdr"},
        {k="out",i=1,r="G.A",c=1,a="x"},{k="out",i=2,r="G.A",c=2,a="x"},
        {k="out",i=2,r="G.A",c=2,a="x"},
        {k="out",i=3,r="G.B",c=3,a="y",x={argc=1,values={["1"]="s"}},v="ok",g="click:Btn"},
        {k="out",i=5,r="G.B",c=5,a="z",s="Script:12"},
        {k="in",r="G.E",c=6},
        {k="out",i=4,r="G.B",c=4,a="w"},
    }
    local m=IN.diskMerge(ram,recs,nil)
    local s=m.stats
    if s.diskOut~=6 or s.matched~=2 or s.diskOnly~=3 or s.dupDropped~=1 or s.diskIn~=1 then return false,"dem "..s.diskOut..","..s.matched..","..s.diskOnly end
    if s.orderViolations~=1 or s.missingSeq~=0 or s.ramOnly~=1 then return false,"thu tu/thieu/ram "..s.orderViolations..","..s.missingSeq..","..s.ramOnly end
    local c=m.calls[1]
    if c.remote~="G.B" or c.seq~=3 or c.observed~=false or not c.fromDisk or c.trigger.kind~="click" or c.trigger.label~="Btn" or c.args.values["1"]~="s" or c.retText~="ok" then return false,"chuyen doi" end
    local lim=IN.diskMerge({},recs,{maxKeep=1})
    return lim.stats.truncated==4 and #lim.calls==1,"cat"
end)
RUM.Tests.add("intel.schema evolution: doi cau truc tham so giua phien va trong phien",function()
    local function mk(n,extra)
        local c={}
        for i=1,n do
            local f={id=i}
            if extra and i>n/2 then f.qty=2 end
            c[#c+1]={remote="G.Buy",clock=i,callIndex=i,args={argc=1,values={["1"]={_t="table",fields=f}}}}
        end
        return c
    end
    local L={}
    local r1=IN.schemaEvolution(L,"S1",1,mk(12,false),nil)
    if r1.status~="BASELINE" or r1.withinSession.changeTotal~=0 or r1.withinSession.status~="OBSERVED" then return false,"mốc" end
    local r2_=IN.schemaEvolution(L,"S2",1,mk(12,true),nil)
    if r2_.status~="OBSERVED_DIFF" or r2_.changeTotal<1 then return false,"giua phien "..tostring(r2_.status) end
    local added=false
    for _,e in ipairs(r2_.changes) do if e.path=="#1.qty" and e.change=="added" then added=true end end
    if not added then return false,"truong moi" end
    local w=r2_.withinSession
    local inSess=false
    for _,e in ipairs(w.changes) do if e.path=="#1.qty" and e.change=="added" then inSess=true end end
    return w.status=="OBSERVED" and inSess and IN.schemaEvolution(nil,"S",1,mk(4,false),nil).status=="NO_LEDGER","trong phien"
end)
RUM.Tests.add("intel.smart correlation: diem tin cay, ha bac khi mo ho / khong tai lap / du lieu kem",function()
    local att={edges={
        {remote="G.Buy",key="Coins",exclusive=6,confirmed=6,ambiguous=0,lag={median=0.4},delta={direction="decrease"}},
        {remote="G.Ping",key="Ping",exclusive=2,confirmed=0,ambiguous=4,lag={median=1}},
    }}
    local causal={results={{remote="G.Buy",key="Coins",verdict="associated_beyond_background"}}}
    local val={byKey={["attr|G.Buy|Coins"]="reproduced",["attr|G.Ping|Ping"]="not_reproduced"}}
    local chains={{remoteId="R:G.Buy",remote="Buy",key="Coins",system="Shop"}}
    local r=IN.smartCorrelation(att,causal,chains,val,nil)
    local a,b=r.links[1],r.links[2]
    if a.remote~="G.Buy" or a.level~="HIGH" or a.system~="Shop" or #a.downgrades~=0 then return false,"manh "..tostring(a.level) end
    if b.level~="LOW" then return false,"yeu" end
    local codes={}
    for _,d in ipairs(b.downgrades) do codes[#codes+1]=d end
    local joined=table.concat(codes,",")
    if not joined:find("not_reproduced",1,true) or not joined:find("ambiguous",1,true) or not joined:find("few_events",1,true) then return false,"ha bac "..joined end
    local lowRel=IN.smartCorrelation(att,causal,chains,val,{level="LOW"})
    return lowRel.links[1].level=="MEDIUM" and IN.smartCorrelation(nil).status=="NO_DATA","du lieu kem"
end)
RUM.Tests.add("intel.spy viewer: chi muc, loc theo remote/ket qua/tham so/trang thai, ket hop",function()
    local calls={
        {callIndex=1,remote="G.Buy",clock=1,argsText="sword",retText="ok",outcome="state_changed",observed=true,stateDiff={Coins={before=100,after=90}},trigger={kind="click",label="BuyBtn"},method="FireServer"},
        {callIndex=2,remote="G.Buy",clock=2,argsText="axe",outcome="failure_message",observed=true,stateDiff={},notices={{kind="failure",text="Not enough"}}},
        {callIndex="D3",remote="G.Sell",clock=3,argsText="sword",fromDisk=true,observed=false},
    }
    local rows=IN.spyIndex(calls,nil)
    if #rows~=3 or rows[3].src~="disk" or rows[1].d[1]~="Coins: 100→90" or rows[2].f~="Not enough" then return false,"chi muc" end
    local function q(s) local o,t=IN.spyFilter(rows,s,10) return t,o end
    if q("remote:buy")~=2 or q("outcome:failure")~=1 or q("arg:sword")~=2 or q("changed")~=1 or q("failed")~=1 then return false,"loc don" end
    if q("src:disk")~=1 or q("unobserved")~=1 or q("state:coins")~=1 or q("trig:click")~=1 or q("remote:buy arg:sword")~=1 then return false,"loc ket hop" end
    local o=select(2,q("sword"))
    return o[1].index==3 and o[1].row.remote=="G.Sell","moi nhat truoc"
end)
RUM.Tests.add("intel.coverage advisor: de xuat tinh huong tu khoang trong (chua goi, chi thanh cong, tham so co dinh, state mo coi, lien ket yeu)",function()
    local calls={}
    for i=1,9 do calls[#calls+1]={remote="G.Buy",observed=true,outcome="state_changed"} end
    calls[#calls+1]={remote="G.Rare",observed=true,outcome="no_change"}
    local r=IN.advisor({calls=calls,uncalled={"Game.Remotes.Craft"},
        argSchema={["G.Buy"]={calls=9,args={{path="#1",constant=true,distinct=1}}}},
        attribution={status="OBSERVED_ATTRIBUTION",events=10,ambiguous=5,unattributedKeys={{key="Timer",events=4,of=6}}},
        smart={links={{remote="G.Ping",key="Ping",level="LOW",downgrades={"few_events"}}}},
        behavior={rules={{remote="G.Buy",cond="x",validation="not_reproduced"}}},
        sequences={preconditions={{remote="G.B",requires="G.A"}}},
        capture={observedShare=0.3}})
    local by={}
    for _,s in ipairs(r.suggestions) do by[s.target]=s end
    if r.suggestions[1].priority~=1 then return false,"uu tien" end
    if not by["Game.Remotes.Craft"] or not by["Buy"] or not by["Rare"] or not by["Timer"] or not by["Ping→Ping"] then return false,"thieu de xuat" end
    local hasAmb,hasSlow=false,false
    for _,s in ipairs(r.suggestions) do if s.target=="nhiều remote cùng lúc" then hasAmb=true end if s.target=="tốc độ thao tác" then hasSlow=true end end
    return hasAmb and hasSlow and #r.suggestions<=10,"mo ho/toc do"
end)

-- FULL SCAN: bao cao tong hop. "HOAN TAT" chi khi moi buoc xong VA ghi da duoc xac minh bang doc lai tep.
function IN.fullReport(inp)
    inp=inp or {}
    local it=inp.intel or {}
    local v=inp.verify or {}
    local L={}
    local stepsOk=#(inp.steps or {})>0
    for _,s in ipairs(inp.steps or {}) do if s.status~="done" then stepsOk=false end end
    local verified=v.status=="VERIFIED"
    local complete=stepsOk and verified
    L[#L+1]="# RUM FULL SCAN — Báo cáo tổng hợp"
    L[#L+1]=("Place %s · phiên %s · %ss"):format(tostring(inp.place),tostring(inp.session),tostring(inp.seconds and math.floor(inp.seconds) or "?"))
    L[#L+1]=""
    if complete then L[#L+1]="**TRẠNG THÁI: HOÀN TẤT** — mọi bước xong và dữ liệu ghi đã được đọc lại, đối chiếu số lượng/thứ tự."
    else
        local why={}
        if not stepsOk then why[#why+1]="có bước chưa xong hoặc lỗi" end
        if not verified then why[#why+1]="ghi dữ liệu "..tostring(v.status or "CHƯA XÁC MINH") end
        L[#L+1]="**TRẠNG THÁI: CHƯA HOÀN TẤT / CHƯA XÁC MINH** — "..table.concat(why,"; ")
    end
    L[#L+1]=""
    L[#L+1]="## Các bước"
    for _,s in ipairs(inp.steps or {}) do L[#L+1]=("- %s %s%s"):format(s.status=="done" and "[x]" or (s.status=="failed" and "[LỖI]" or "[ ]"),tostring(s.name),(s.detail and s.detail~="") and (" — "..tostring(s.detail)) or "") end
    L[#L+1]=""
    L[#L+1]="## Xác minh ghi (Verified Recording)"
    L[#L+1]="- Kết quả: "..tostring(v.status or "CHƯA CHẠY")
    if v.expected and v.found then
        L[#L+1]=("- Đối chiếu: dòng trong tệp %s / bộ ghi báo %s; bản ghi gọi %s / hook thấy %s; lỗi đọc %s; sai thứ tự %s; trùng %s; hụt mã %s."):format(
            tostring(v.found.lines),tostring(v.expected.lines),tostring(v.found.out),tostring(v.expected.out),tostring(v.found.parseErrors),tostring(v.found.orderViolations),tostring(v.found.dups),tostring(v.found.gaps))
    end
    for _,r in ipairs(v.reasons or {}) do L[#L+1]=("- [%s] %s"):format(tostring(r.code),tostring(r.detail)) end
    if v.file then L[#L+1]="- Tệp: "..tostring(v.file) end
    local d=inp.disk or it.disk
    if d then
        L[#L+1]=""
        L[#L+1]="## Disk-to-Analysis"
        L[#L+1]=("- RAM %d lần gọi · đĩa %d lần gọi ra (%d vào) · khớp RAM %d · CHỈ trên đĩa %d (đã đưa vào phân tích) · trùng loại %d · sai thứ tự %d · hụt mã %d%s."):format(
            d.ram or 0,d.diskOut or 0,d.diskIn or 0,d.matched or 0,d.diskOnly or 0,d.dupDropped or 0,d.orderViolations or 0,d.missingSeq or 0,(d.truncated or 0)>0 and (" · bị cắt "..d.truncated) or "")
        L[#L+1]="- Bản ghi chỉ có trên đĩa không có kết quả đo state (observed=false): chỉ dùng cho nhật ký, cấu trúc tham số, chuỗi; không dùng làm bằng chứng nhân quả."
    end
    local sc=it.schemaEvolution
    if sc then
        L[#L+1]=""
        L[#L+1]="## Schema Evolution"
        L[#L+1]="- Trạng thái: "..tostring(sc.status)..(sc.note and (" — "..sc.note) or "")
        for i,e in ipairs(sc.changes or {}) do if i<=8 then L[#L+1]=("  · %s %s: %s %s→%s"):format(lastSeg(e.remote),tostring(e.path),e.change,tostring(e.before or "-"),tostring(e.after or "-")) end end
        local w=sc.withinSession
        if w and w.status=="OBSERVED" and (w.changeTotal or 0)>0 then
            L[#L+1]=("- Trong phiên (nửa đầu vs nửa sau): %d thay đổi."):format(w.changeTotal)
            for i,e in ipairs(w.changes or {}) do if i<=4 then L[#L+1]=("  · %s %s: %s"):format(lastSeg(e.remote),tostring(e.path),e.change) end end
        end
    end
    local sm=it.smart
    if sm and sm.status=="OBSERVED_LINKS" then
        L[#L+1]=""
        L[#L+1]="## Smart Correlation (Remote → State)"
        for i,l in ipairs(sm.links or {}) do if i<=8 then L[#L+1]=("- %s → %s%s: %s (%s)%s"):format(lastSeg(l.remote),tostring(l.key),l.system and (" ["..tostring(l.system).."]") or "",tostring(l.level),tostring(l.score),#l.downgrades>0 and (" · hạ bậc: "..table.concat(l.downgrades,",")) or "") end end
    end
    local ad=it.advisor
    if ad and #(ad.suggestions or {})>0 then
        L[#L+1]=""
        L[#L+1]="## Coverage Advisor — nên kiểm thử thêm"
        for i,x in ipairs(ad.suggestions) do if i<=8 then L[#L+1]=("- (ưu tiên %d) %s: %s — %s"):format(x.priority,tostring(x.target),x.scenario,x.reason) end end
    end
    L[#L+1]=""
    L[#L+1]="## Giới hạn chưa kiểm chứng"
    L[#L+1]="- Chỉ thấy lần gọi Remote đi qua hook namecall; cách gọi khác không có trong số liệu."
    L[#L+1]="- \"Đã xác minh\" nghĩa là tệp khớp với bộ đếm của chính bộ ghi (số dòng, mã tăng dần, không hụt); không chứng minh hook thấy mọi lần gọi."
    L[#L+1]="- Mọi liên kết, quy luật, điều kiện là GIẢ THUYẾT quan sát phía client; ngưỡng thống kê chưa hiệu chỉnh trên nhiều game."
    return table.concat(L,"\n").."\n",complete
end
RUM.Tests.add("intel.full report: chi HOAN TAT khi moi buoc xong va ghi da xac minh",function()
    local steps={{name="Quét",status="done"},{name="Ghi",status="done"},{name="Phân tích",status="done"}}
    local good,c1=IN.fullReport({steps=steps,verify={status="VERIFIED",expected={lines=5,out=4},found={lines=5,out=4,parseErrors=0,orderViolations=0,dups=0,gaps=0}},place=1,session="S"})
    if not c1 or not good:find("TRẠNG THÁI: HOÀN TẤT",1,true) then return false,"hoan tat" end
    local bad,c2=IN.fullReport({steps=steps,verify={status="INCOMPLETE",reasons={{code="pending",detail="còn 3 bản ghi chưa ghi"}}}})
    if c2 or not bad:find("CHƯA HOÀN TẤT",1,true) or not bad:find("còn 3 bản ghi",1,true) then return false,"khong duoc bao hoan tat" end
    local none,c3=IN.fullReport({steps=steps,verify=nil})
    local fail,c4=IN.fullReport({steps={{name="Quét",status="failed"}},verify={status="VERIFIED"}})
    return (not c3) and (not c4) and none:find("CHƯA XÁC MINH",1,true)~=nil,"thieu xac minh"
end)

-- ---------- 16) V11 EXPORT: du lieu goc + ket qua phan tich, dong bo phien, so sanh hai lan chay ----------
-- plain(): chuyen sang cau truc JSON an toan. Moi lan cat (do sau / so phan tu) DEU duoc dem trong plainCuts, khong cat am tham.
local plainCuts={depth=0,elems=0}
local PLAIN_DEPTH,PLAIN_ELEMS=48,20000
function IN.plainReset() plainCuts={depth=0,elems=0} end
function IN.plainStats() return {depth=plainCuts.depth,elems=plainCuts.elems} end
local function plain(v,depth)
    depth=depth or 0
    local t=type(v)
    if t=="number" then
        if v~=v then return "NaN" elseif v==math.huge then return "inf" elseif v==-math.huge then return "-inf" end
        return v
    elseif t=="string" or t=="boolean" then return v
    elseif t=="table" then
        if depth>=PLAIN_DEPTH then plainCuts.depth=plainCuts.depth+1;return "<depth_limit>" end
        local o,n={}, 0
        if #v>0 then
            for i,x in ipairs(v) do if i<=PLAIN_ELEMS then o[i]=plain(x,depth+1) else n=n+1 end end
            if n>0 then plainCuts.elems=plainCuts.elems+n;o[#o+1]="<+"..n.." more>" end
        else
            local ks={}
            for k in pairs(v) do if type(k)=="string" or type(k)=="number" then ks[#ks+1]=k end end
            table.sort(ks,function(a,b) return tostring(a)<tostring(b) end)
            for i,k in ipairs(ks) do if i<=PLAIN_ELEMS then o[tostring(k)]=plain(v[k],depth+1) else n=n+1 end end
            if n>0 then plainCuts.elems=plainCuts.elems+n;o["<more>"]=n end
        end
        return o
    elseif v==nil then return nil end
    return tostring(v)
end
IN.plain=plain
function IN.dbgStr(t)
    if type(t)~="table" then return tostring(t) end
    local o={}
    for k,v in pairs(t) do o[#o+1]=tostring(k).."="..(type(v)=="table" and IN.dbgStr(v) or tostring(v)) end
    table.sort(o)
    return "{"..table.concat(o,",").."}"
end

-- Remote_Raw.jsonl: moi dong la 1 su kien; dong dau la header, dong cuoi la footer co tong so de doc lai doi chieu.
-- diskRecs (neu co) la nguon DAY DU: moi ban ghi tren dia (ca goi ra va server->client), RAM chi bo sung ket qua do state / trigger / caller.
function IN.v11Raw(calls,incoming,sid,sessionInfo,diskRecs)
    local st={out=0,incoming=0,disk=0,ramOnly=0,notMeasured=0,foreign=0,direct=0,namecall=0,unknownVia=0,dupDropped=0,
        fidelity={complete=0,full=0,truncated=0,bounded=0,none=0},retBounded=0}
    local function isForeign(scanId)
        local sc=scanId and tostring(scanId) or nil
        if sid and sc and sc:sub(1,#sid+1)~=sid.."-" then st.foreign=st.foreign+1;return true end
        return false
    end
    local function ramFid(args)
        if type(args)~="table" then return "none" end
        return args.lossy and "bounded" or "complete"
    end
    local ramBy,ramInBy,ramList,ramInList={}, {}, {}, {}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil and not isForeign(c.scanId) then
            ramList[#ramList+1]=c
            if c.seq~=nil then ramBy[c.seq]=c end
        end
    end
    for _,e in ipairs(incoming or {}) do
        if type(e)=="table" and not e.fromDisk then
            ramInList[#ramInList+1]=e
            if e.seq~=nil then ramInBy[e.seq]=e end
        end
    end
    local ev={}
    local function addOut(e) ev[#ev+1]=e end
    local usedRam,usedIn={}, {}
    if diskRecs then
        local seen,seenIn={}, {}
        for _,r in ipairs(diskRecs) do
            if type(r)=="table" and r.k=="out" and r.i~=nil then
                if seen[r.i] then st.dupDropped=st.dupDropped+1
                elseif not isForeign(r.u) then
                    seen[r.i]=true
                    local c=ramBy[r.i]
                    if c then usedRam[c]=true end
                    local fid=IN.recFidelity(r)
                    st.fidelity[fid]=(st.fidelity[fid] or 0)+1
                    local measured=c and c.observed==true or false
                    if not measured then st.notMeasured=st.notMeasured+1 end
                    local via=r.w
                    if via=="direct" then st.direct=st.direct+1 elseif via=="namecall" then st.namecall=st.namecall+1 else st.unknownVia=st.unknownVia+1 end
                    st.disk=st.disk+1;st.out=st.out+1
                    if r.v~=nil and not r.vxf and not (type(r.vx)=="table" and not r.vx.lossy) then st.retBounded=st.retBounded+1 end
                    addOut({record="event",dir="out",session=sid,seq=r.i,t=r.t,clock=r.c,serverTime=r.sv,invokeSeconds=r.d,remote=tostring(r.r),class=r.cl,method=r.m,via=via or "unknown",
                        source=c and "disk+ram" or "disk",
                        args=plain(r.xf or r.x),argsFidelity=fid,argsTruncation=r.xf and plain(r.xf.truncated) or nil,argsText=r.a,
                        ret=plain(r.vxf or r.vx),retText=r.v,
                        observation=measured and "state_measured" or "not_measured",
                        notMeasuredReason=(not measured) and (c and (c.skipReason or "not_measured") or "disk_only_record_no_state_measure") or nil,
                        outcome=measured and c.outcome or nil,latency=measured and c.latency or nil,stateDiff=measured and plain(c.stateDiff) or nil,
                        trigger=c and plain(c.trigger) or (r.g and {text=r.g} or nil),caller=c and plain(c.caller) or (r.s and {text=r.s} or nil),scanId=r.u})
                end
            elseif type(r)=="table" and r.k=="in" and r.i~=nil then
                if seenIn[r.i] then st.dupDropped=st.dupDropped+1
                elseif not isForeign(r.u) then
                    seenIn[r.i]=true
                    local e=ramInBy[r.i]
                    if e then usedIn[e]=true end
                    local fid=IN.recFidelity(r)
                    st.fidelity[fid]=(st.fidelity[fid] or 0)+1
                    st.disk=st.disk+1;st.incoming=st.incoming+1
                    addOut({record="event",dir="in",session=sid,seq=r.i,t=r.t,clock=r.c,serverTime=r.sv,method=r.m or "OnClientEvent",ret=plain(r.vx),remote=tostring(r.r),class=r.cl,source=e and "disk+ram" or "disk",
                        args=plain(r.xf or r.x),argsFidelity=fid,argsTruncation=r.xf and plain(r.xf.truncated) or nil,argsText=r.a,scanId=r.u,
                        respondsTo=e and e.respondsTo or nil,latencySeconds=e and e.latencySeconds or nil,link=e and e.link or nil})
                end
            end
        end
    end
    for _,c in ipairs(ramList) do
        if not usedRam[c] then
            local measured=c.observed==true
            local via=c.via
            if via=="direct" then st.direct=st.direct+1 elseif via=="namecall" then st.namecall=st.namecall+1 else st.unknownVia=st.unknownVia+1 end
            if not measured then st.notMeasured=st.notMeasured+1 end
            local fid=c.argsFidelity or ramFid(c.args)
            st.fidelity[fid]=(st.fidelity[fid] or 0)+1
            if c.fromDisk then st.disk=st.disk+1 else st.ramOnly=st.ramOnly+1 end
            st.out=st.out+1
            addOut({record="event",dir="out",session=sid,seq=c.seq,t=c.t,clock=r2(ck(c)),serverTime=c.serverTime,invokeSeconds=c.invokeSeconds,remote=tostring(c.remote),class=c.className,method=c.method,via=via or "unknown",source=c.fromDisk and "disk" or "ram_only",
                args=plain(c.args),argsFidelity=fid,argsText=c.argsText,ret=plain(c.ret),retText=c.retText,
                observation=measured and "state_measured" or "not_measured",notMeasuredReason=(not measured) and (c.skipReason or (c.fromDisk and "disk_only_record_no_state_measure" or "not_measured")) or nil,
                outcome=measured and c.outcome or nil,latency=measured and c.latency or nil,stateDiff=measured and plain(c.stateDiff) or nil,
                trigger=plain(c.trigger),caller=plain(c.caller),scanId=c.scanId})
        end
    end
    for _,e in ipairs(ramInList) do
        if not usedIn[e] then
            local fid=ramFid(e.args)
            st.fidelity[fid]=(st.fidelity[fid] or 0)+1
            st.ramOnly=st.ramOnly+1;st.incoming=st.incoming+1
            addOut({record="event",dir="in",session=sid,seq=e.seq,t=e.t,clock=tonumber(e.clock),remote=tostring(e.remote),class=e.className,source="ram_only",args=plain(e.args),argsFidelity=fid,argsText=e.argsText,respondsTo=e.respondsTo,latencySeconds=e.latencySeconds,link=e.link})
        end
    end
    table.sort(ev,function(a,b)
        local x,y=tonumber(a.clock) or tonumber(a.t) or 0,tonumber(b.clock) or tonumber(b.t) or 0
        if x~=y then return x<y end
        if a.dir~=b.dir then return a.dir<b.dir end
        return (tonumber(a.seq) or 0)<(tonumber(b.seq) or 0)
    end)
    local lines={{record="header",schema="RUM_V11_RAW_V1",session=sid,sessionInfo=plain(sessionInfo),
        note="Mỗi dòng record=event là 1 lần quan sát. observation=not_measured: KHÔNG đo được kết quả state. argsFidelity: complete/full = tham số nguyên vẹn; truncated/bounded = đã bị cắt theo giới hạn (xem argsTruncation)."}}
    for i,e in ipairs(ev) do e.n=i;lines[#lines+1]=e end
    st.events=#ev
    lines[#lines+1]={record="footer",session=sid,events=#ev,outgoing=st.out,incoming=st.incoming,stats=st}
    return lines,st
end

-- Behavior_Timeline.json: hanh dong UI + goi Remote + doi state tren cung truc thoi gian
function IN.v11Timeline(calls,ST,intel,sid,opts)
    opts=opts or {}
    local maxEv=opts.maxEvents or 20000
    local ev={}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            local t=ck(c)
            ev[#ev+1]={t=r2(t),kind="remote",remote=tostring(c.remote),args=tostring(c.argsText or ""):sub(1,120),outcome=c.observed==true and c.outcome or "not_measured",source=c.fromDisk and "disk" or "ram",via=c.via}
            if type(c.trigger)=="table" and c.trigger.kind then
                ev[#ev+1]={t=r2(t-(tonumber(c.trigger.ageSeconds) or 0)),kind="action",label=tostring(c.trigger.kind)..":"..tostring(c.trigger.label or c.trigger.path or "?"),remote=tostring(c.remote)}
            end
        end
    end
    local stN,stDropped=0,0
    for _,e in ipairs(ST and ST.log or {}) do
        if type(e)=="table" and e.c~=nil then
            if stN<(opts.maxState or 20000) then
                stN=stN+1
                ev[#ev+1]={t=r2(tonumber(e.c) or 0),kind="state",key=tostring(e.k),from=plain(e.from),to=plain(e.to)}
            else stDropped=stDropped+1 end
        end
    end
    local order={action=1,remote=2,state=3}
    table.sort(ev,function(a,b) if a.t~=b.t then return a.t<b.t end if a.kind~=b.kind then return order[a.kind]<order[b.kind] end return tostring(a.remote or a.key or a.label)<tostring(b.remote or b.key or b.label) end)
    local trunc=0
    if #ev>maxEv then
        trunc=#ev-maxEv
        local keep={}
        for i=#ev-maxEv+1,#ev do keep[#keep+1]=ev[i] end
        ev=keep
    end
    local cnt={remote=0,action=0,state=0}
    for _,e in ipairs(ev) do cnt[e.kind]=cnt[e.kind]+1 end
    intel=intel or {}
    local at=intel.attribution
    return {schema="RUM_V11_TIMELINE_V1",session=sid,events=ev,counts=cnt,truncatedOldest=trunc,stateEventsDropped=stDropped,
        timeBase="os.clock của executor (giây); các sự kiện cùng trục thời gian",
        links={remoteToState=plain(cap(intel.smart and intel.smart.links or {},12)),attribution=at and {status=at.status,events=at.events,ambiguous=at.ambiguous,edges=plain(cap(at.edges or {},12))} or nil},
        sequences=plain(cap(intel.sequences and intel.sequences.preconditions or {},12)),
        rules=plain(cap(intel.behavior and intel.behavior.rules or {},12)),
        note="Liên kết Remote→State là tương quan quan sát; mọi quy luật là GIẢ THUYẾT."}
end

-- Session Comparison: tom tat moi phien theo Remote, luu so sach, so voi phien truoc
local function sessionSummary(calls)
    local by={}
    for _,c in ipairs(calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            local rm=tostring(c.remote)
            local x=by[rm]
            if not x then x={n=0,m=0,ok=0,fail=0,keys={}};by[rm]=x end
            x.n=x.n+1
            if c.observed==true then
                x.m=x.m+1
                if c.outcome=="state_changed" then x.ok=x.ok+1 elseif c.outcome=="failure_message" then x.fail=x.fail+1 end
                if type(c.stateDiff)=="table" then for k in pairs(c.stateDiff) do x.keys[tostring(k)]=true end end
            end
        end
    end
    local names={}
    for rm in pairs(by) do names[#names+1]=rm end
    table.sort(names,function(a,b) if by[a].n~=by[b].n then return by[a].n>by[b].n end return a<b end)
    local out={}
    for i,rm in ipairs(names) do
        if i<=150 then
            local ks={}
            for k in pairs(by[rm].keys) do ks[#ks+1]=k end
            table.sort(ks)
            if #ks>12 then for i2=#ks,13,-1 do ks[i2]=nil end end
            out[rm]={n=by[rm].n,m=by[rm].m,ok=by[rm].ok,fail=by[rm].fail,keys=ks}
        end
    end
    return out
end
function IN.sessionCompare(ledger,sid,ver,calls)
    local cur=sessionSummary(calls)
    local res={status="BASELINE",session=sid,remotes=0}
    for _ in pairs(cur) do res.remotes=res.remotes+1 end
    if type(ledger)~="table" then res.status="NO_LEDGER";return res end
    local oc=ledger.sessCur
    if type(oc)=="table" and oc.sid~=sid then ledger.sessPrev=oc end
    ledger.sessCur={sid=sid,ver=ver,remotes=cur}
    local pv=ledger.sessPrev
    if type(pv)~="table" or type(pv.remotes)~="table" then res.note="Phiên đầu tiên: đã lưu làm mốc so sánh.";return res end
    res.status="OBSERVED_DIFF";res.previousSession=pv.sid;res.previousVersion=pv.ver
    local new,missing,changed={}, {}, {}
    for rm,c in pairs(cur) do
        local p=pv.remotes[rm]
        if not p then new[#new+1]={remote=rm,calls=c.n}
        else
            local why={}
            if c.n>=3 and p.n>=3 then
                local ratio=c.n/p.n
                if ratio>=2 or ratio<=0.5 then why[#why+1]=("số lần gọi %d→%d"):format(p.n,c.n) end
            end
            if c.m>=3 and p.m>=3 then
                local a,b=p.ok/p.m,c.ok/c.m
                if math.abs(a-b)>=0.3 then why[#why+1]=("tỉ lệ đổi state %d%%→%d%%"):format(math.floor(a*100),math.floor(b*100)) end
            end
            local pk,ck_={}, {}
            for _,k in ipairs(p.keys or {}) do pk[k]=true end
            local addK,lostK={}, {}
            for _,k in ipairs(c.keys or {}) do ck_[k]=true if not pk[k] then addK[#addK+1]=k end end
            for _,k in ipairs(p.keys or {}) do if not ck_[k] then lostK[#lostK+1]=k end end
            if #addK>0 then why[#why+1]="state mới: "..table.concat(addK,",") end
            if #lostK>0 then why[#why+1]="mất state: "..table.concat(lostK,",") end
            if #why>0 then changed[#changed+1]={remote=rm,changes=why} end
        end
    end
    for rm,p in pairs(pv.remotes) do if not cur[rm] then missing[#missing+1]={remote=rm,previousCalls=p.n} end end
    local function byRemote(a,b) return a.remote<b.remote end
    table.sort(new,byRemote);table.sort(missing,byRemote);table.sort(changed,byRemote)
    res.newRemotes=cap(new,15);res.missingRemotes=cap(missing,15);res.changed=cap(changed,15)
    res.totals={new=#new,missing=#missing,changed=#changed}
    res.note="Remote 'thiếu' có thể chỉ do lần chơi này không thực hiện hành động đó, không phải game đã bỏ."
    return res
end

-- Script_Behavior_Report.json: chuc nang, chu trinh lap, ket qua, muc tin cay; bang chuc nang da chay / chua chay kem bang chung
local FUNC_WORDS={{"buy","shop"},{"purchase","shop"},{"sell","shop"},{"equip","inventory"},{"unequip","inventory"},{"inventory","inventory"},{"attack","combat"},{"damage","combat"},{"hit","combat"},{"skill","combat"},{"ability","combat"},
    {"collect","reward"},{"claim","reward"},{"reward","reward"},{"daily","reward"},{"quest","quest"},{"mission","quest"},{"teleport","travel"},{"warp","travel"},{"trade","trade"},{"upgrade","progression"},{"craft","progression"},{"level","progression"},{"rebirth","progression"},
    {"pet","pets"},{"hatch","pets"},{"egg","pets"},{"spawn","spawn"},{"respawn","spawn"},{"chat","social"},{"emote","social"},{"data","data"},{"analytics","telemetry"},{"log","telemetry"}}
local function funcGuess(remote)
    local l=lastSeg(tostring(remote)):lower()
    for _,w in ipairs(FUNC_WORDS) do if l:find(w[1],1,true) then return w[2] end end
    return nil
end
local function cycleOf(times)
    local n=#times
    if n<5 then return {kind="too_few",samples=n} end
    local iv,sum={}, 0
    for i=2,n do local d=times[i]-times[i-1];iv[#iv+1]=d;sum=sum+d end
    local mean=sum/#iv
    local sq=0
    for _,d in ipairs(iv) do sq=sq+(d-mean)^2 end
    local std=math.sqrt(sq/#iv)
    local s=table.clone and table.clone(iv) or {unpack and unpack(iv) or table.unpack(iv)}
    table.sort(s)
    local med=s[math.ceil(#s/2)]
    local dev={}
    for _,d in ipairs(iv) do dev[#dev+1]=math.abs(d-med) end
    table.sort(dev)
    local mad=dev[math.ceil(#dev/2)]
    local cv=mean>0 and std/mean or 0
    local madRatio=med>0 and mad/med or 0
    local kind
    if med<0.3 then kind="burst_or_spam"
    elseif madRatio<=0.15 then kind="periodic"
    elseif cv>=0.8 then kind="irregular_player_driven"
    else kind="semi_regular" end
    return {kind=kind,samples=n,medianInterval=r2(med),meanInterval=r2(mean),cv=r2(cv),madRatio=r2(madRatio),period=(kind=="periodic") and r2(med) or nil}
end
function IN.v11ScriptBehavior(inp)
    inp=inp or {}
    local it=inp.intel or {}
    local by,order={}, {}
    for _,c in ipairs(inp.calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            local rm=tostring(c.remote)
            local x=by[rm]
            if not x then
                x={remote=rm,n=0,m=0,times={},out={},keys={},trig={},callers={},sample={}}
                by[rm]=x;order[#order+1]=rm
            end
            x.n=x.n+1
            x.times[#x.times+1]=ck(c)
            local measured=c.observed==true
            if measured then
                x.m=x.m+1
                local o=tostring(c.outcome or "none")
                x.out[o]=(x.out[o] or 0)+1
                if type(c.stateDiff)=="table" then for k in pairs(c.stateDiff) do x.keys[tostring(k)]=(x.keys[tostring(k)] or 0)+1 end end
                if o=="failure_message" and not x.failEv then x.failEv={seq=c.seq,callIndex=c.callIndex,args=tostring(c.argsText or ""):sub(1,100)} end
                if o=="state_changed" and not x.okEv then x.okEv={seq=c.seq,callIndex=c.callIndex,args=tostring(c.argsText or ""):sub(1,100)} end
            end
            if type(c.trigger)=="table" and c.trigger.kind then local k=tostring(c.trigger.kind);x.trig[k]=(x.trig[k] or 0)+1 end
            if type(c.caller)=="table" and (c.caller.script or c.caller.source) then local k=tostring(c.caller.script or c.caller.source);x.callers[k]=(x.callers[k] or 0)+1 end
            if not x.first then x.first={seq=c.seq,callIndex=c.callIndex,args=tostring(c.argsText or ""):sub(1,100),source=c.fromDisk and "disk" or "ram"} end
            x.last={seq=c.seq,callIndex=c.callIndex}
        end
    end
    local smart={}
    for _,l in ipairs(it.smart and it.smart.links or {}) do
        local k=l.remote
        if not smart[k] or l.score>smart[k].score then smart[k]=l end
    end
    local pre,rules={}, {}
    for _,p in ipairs(it.sequences and it.sequences.preconditions or {}) do pre[tostring(p.remote)]=pre[tostring(p.remote)] or {};local t=pre[tostring(p.remote)];t[#t+1]=tostring(p.requires) end
    for _,r in ipairs(it.behavior and it.behavior.rules or {}) do rules[tostring(r.remote)]=rules[tostring(r.remote)] or {};local t=rules[tostring(r.remote)];t[#t+1]={cond=r.cond,validation=r.validation} end
    table.sort(order,function(a,b) if by[a].n~=by[b].n then return by[a].n>by[b].n end return a<b end)
    local funcs={}
    local function top(map,n)
        local l={}
        for k,v in pairs(map) do l[#l+1]={k,v} end
        table.sort(l,function(a,b) if a[2]~=b[2] then return a[2]>b[2] end return a[1]<b[1] end)
        local o={}
        for i=1,math.min(n,#l) do o[i]={name=l[i][1],count=l[i][2]} end
        return o
    end
    for _,rm in ipairs(order) do
        local x=by[rm]
        table.sort(x.times)
        local cyc=cycleOf(x.times)
        local okN,failN=x.out.state_changed or 0,x.out.failure_message or 0
        local score,why=0,{}
        if x.m>=8 then score=score+0.3 elseif x.m>=3 then score=score+0.15 else why[#why+1]="ít_lần_đo("..x.m..")" end
        if x.m>0 then
            local modeN=0
            for _,v in pairs(x.out) do if v>modeN then modeN=v end end
            if modeN/x.m>=0.8 then score=score+0.2 else why[#why+1]="kết_quả_không_nhất_quán" end
        end
        if cyc.kind=="periodic" then score=score+0.15 end
        local sm=smart[rm]
        if sm then if sm.level=="HIGH" then score=score+0.3 elseif sm.level=="MEDIUM" then score=score+0.15 else why[#why+1]="liên_kết_state_yếu" end else why[#why+1]="chưa_có_liên_kết_state" end
        if x.n>0 and x.m/x.n<0.5 then score=score-0.2;why[#why+1]="nhiều_lần_gọi_chưa_đo_được_kết_quả" end
        score=math.max(0,math.min(1,score))
        local level=score>=0.7 and "HIGH" or (score>=0.4 and "MEDIUM" or "LOW")
        funcs[#funcs+1]={remote=rm,functionGuess=funcGuess(rm),guessBasis=funcGuess(rm) and "chỉ từ tên remote (giả thuyết)" or nil,
            calls=x.n,measured=x.m,notMeasured=x.n-x.m,
            outcomes=plain(x.out),successRate=x.m>0 and r2(okN/x.m) or nil,failureRate=x.m>0 and r2(failN/x.m) or nil,
            stateKeysChanged=top(x.keys,8),triggers=top(x.trig,4),callerScripts=top(x.callers,3),
            cycle=cyc,preconditions=pre[rm],rules=rules[rm],remoteToState=sm and {key=sm.key,level=sm.level,score=sm.score,downgrades=sm.downgrades} or nil,
            confidence={level=level,score=r2(score),limits=why},
            evidence={first=x.first,last=x.last,success=x.okEv,failure=x.failEv}}
    end
    -- bang chuc nang da chay / chua chay (moi remote da biet)
    local matrix={ids={}}
    local cnt={exercised_measured=0,exercised_unmeasured=0,not_exercised=0}
    for _,k in ipairs(inp.known or {}) do
        local id=tostring(k.id or k)
        local x=by[id]
        local row={remote=id,className=type(k)=="table" and k.className or nil}
        if not x then row.status="not_exercised";row.evidence="không có lần gọi nào trong phiên"
        elseif x.m>0 then row.status="exercised_measured";row.evidence=("%d lần gọi, %d lần đo được kết quả"):format(x.n,x.m);row.sample=x.first
        else row.status="exercised_unmeasured";row.evidence=("%d lần gọi nhưng chưa đo được kết quả state"):format(x.n);row.sample=x.first end
        if x and x.n<3 then row.limit="dưới 3 lần gọi: chưa đủ để kết luận" end
        cnt[row.status]=cnt[row.status]+1
        matrix[#matrix+1]=row
    end
    matrix.ids=nil
    local ref=inp.reference
    return {schema="RUM_V11_SCRIPT_BEHAVIOR_V1",session=inp.session,
        summary={functions=#funcs,highConfidence=(function() local n=0 for _,f in ipairs(funcs) do if f.confidence.level=="HIGH" then n=n+1 end end return n end)(),
            periodic=(function() local n=0 for _,f in ipairs(funcs) do if f.cycle.kind=="periodic" then n=n+1 end end return n end)(),
            matrix=cnt},
        functions=funcs,functionMatrix=matrix,referenceComparison=ref,
        note="Chức năng/chu trình/độ tin cậy là GIẢ THUYẾT quan sát phía client. 'periodic' = khoảng cách giữa các lần gọi gần như đều (độ lệch trung vị ≤15%), có thể là vòng lặp tự động hoặc nhịp chơi đều. functionGuess chỉ dựa trên tên remote."}
end

-- Nhat ky chuan (reference): luu chu ky hanh vi cua mot phien chuan, doi chieu phien kiem thu thuc te voi no
function IN.referenceBuild(report,schema,place,sid,utc)
    local refs={}
    local sigs=schemaSigs(schema or {})
    for _,f in ipairs(report and report.functions or {}) do
        local sg=sigs[f.remote]
        local ks={}
        for _,k in ipairs(f.stateKeysChanged or {}) do ks[#ks+1]=k.name end
        refs[f.remote]={calls=f.calls,measured=f.measured,successRate=f.successRate,period=f.cycle and f.cycle.period,cycleKind=f.cycle and f.cycle.kind,stateKeys=ks,argPaths=sg and sg.paths or nil,argc=sg and sg.argc or nil}
    end
    return {schema="RUM_V11_REFERENCE_V1",place=place,session=sid,builtUtc=utc,remotes=refs,
        note="Nhật ký chuẩn: tạo từ một phiên kiểm thử đã được người dùng xác nhận là đúng. Có thể thay bằng tệp cùng định dạng do bạn tự lập."}
end
function IN.referenceCompare(ref,report,schema)
    if type(ref)~="table" or ref.schema~="RUM_V11_REFERENCE_V1" or type(ref.remotes)~="table" then return {status="NO_REFERENCE"} end
    local cur={}
    for _,f in ipairs(report and report.functions or {}) do cur[f.remote]=f end
    local sigs=schemaSigs(schema or {})
    local missing,unexpected,dev={}, {}, {}
    local matched,total=0,0
    for rm,r in pairs(ref.remotes) do
        total=total+1
        local f=cur[rm]
        if not f then missing[#missing+1]={remote=rm,expectedCalls=r.calls}
        else
            matched=matched+1
            local why={}
            if r.successRate and f.successRate and math.abs(r.successRate-f.successRate)>=0.3 then why[#why+1]=("tỉ lệ đổi state %d%%→%d%%"):format(math.floor(r.successRate*100),math.floor(f.successRate*100)) end
            if r.period and f.cycle and f.cycle.period then
                local ratio=f.cycle.period/r.period
                if ratio>=1.5 or ratio<=0.67 then why[#why+1]=("chu kỳ %.2fs→%.2fs"):format(r.period,f.cycle.period) end
            elseif r.cycleKind=="periodic" and f.cycle and f.cycle.kind~="periodic" and f.cycle.kind~="too_few" then why[#why+1]="mất tính chu kỳ ("..tostring(f.cycle.kind)..")" end
            local sg=sigs[rm]
            if sg and r.argPaths then
                local add,lost={}, {}
                for p,s in pairs(sg.paths) do if r.argPaths[p]==nil then add[#add+1]=p elseif r.argPaths[p]~=s then add[#add+1]=p.."(kiểu)" end end
                for p in pairs(r.argPaths) do if sg.paths[p]==nil then lost[#lost+1]=p end end
                table.sort(add);table.sort(lost)
                if #add>0 then why[#why+1]="tham số mới/đổi: "..table.concat(add,",") end
                if #lost>0 then why[#why+1]="tham số mất: "..table.concat(lost,",") end
            end
            local rk={}
            for _,k in ipairs(r.stateKeys or {}) do rk[k]=true end
            local ck2={}
            for _,k in ipairs(f.stateKeysChanged or {}) do ck2[k.name]=true end
            local addK,lostK={}, {}
            for k in pairs(ck2) do if not rk[k] then addK[#addK+1]=k end end
            for k in pairs(rk) do if not ck2[k] then lostK[#lostK+1]=k end end
            table.sort(addK);table.sort(lostK)
            if #addK>0 then why[#why+1]="state mới: "..table.concat(addK,",") end
            if #lostK>0 then why[#why+1]="mất state: "..table.concat(lostK,",") end
            if #why>0 then dev[#dev+1]={remote=rm,deviations=why} end
        end
    end
    for rm,f in pairs(cur) do if ref.remotes[rm]==nil then unexpected[#unexpected+1]={remote=rm,calls=f.calls} end end
    local function byR(a,b) return a.remote<b.remote end
    table.sort(missing,byR);table.sort(unexpected,byR);table.sort(dev,byR)
    local conform=total>0 and (total-#missing-#dev)/total or 0
    return {status="COMPARED",referenceSession=ref.session,referenceBuiltUtc=ref.builtUtc,referenceRemotes=total,matched=matched,
        conformance=r2(conform),missing=cap(missing,30),unexpected=cap(unexpected,30),deviations=cap(dev,30),
        totals={missing=#missing,unexpected=#unexpected,deviations=#dev},
        note="Khớp = remote có mặt và không lệch quá ngưỡng (đổi state ≥30 điểm %, chu kỳ ±50%, đổi cấu trúc tham số hoặc khóa state). Phiên thiếu remote chuẩn có thể do chưa thực hiện hành động đó."}
end

-- Coverage_Report.json: do phu + danh sach hoat dong CHUA xac minh
function IN.v11Coverage(inp)
    inp=inp or {}
    local it=inp.intel or {}
    local un={}
    local function add(id,what,count,reason) un[#un+1]={id=id,what=what,count=count,reason=reason} end
    local notMeasured,reasons,disk=0,{},0
    for _,c in ipairs(inp.calls or {}) do
        if type(c)=="table" and c.remote~=nil then
            if c.observed~=true then
                notMeasured=notMeasured+1
                local r=c.skipReason or (c.fromDisk and "disk_only_record_no_state_measure" or "not_measured")
                reasons[r]=(reasons[r] or 0)+1
            end
            if c.fromDisk then disk=disk+1 end
        end
    end
    if notMeasured>0 then add("calls_not_measured","Lần gọi Remote đã ghi nhưng không đo được kết quả state",notMeasured,plain(reasons)) end
    if #(inp.uncalled or {})>0 then add("remotes_never_called","Remote có trong kho nhưng chưa từng được gọi khi ghi",#inp.uncalled,"chưa có hành động kích hoạt trong phiên") end
    local v=inp.verify
    if not v or v.status~="VERIFIED" then add("recording_not_verified","Nhật ký thô chưa được xác minh đầy đủ",1,v and v.status or "NOT_RUN") end
    local d=inp.disk or {}
    if (d.inTruncated or 0)>0 or (d.truncated or 0)>0 then add("disk_merge_truncated","Bản ghi trên đĩa vượt giới hạn ghép vào phân tích",(d.inTruncated or 0)+(d.truncated or 0),"đã đạt maxKeep="..tostring(d.maxKeep)) end
    if (d.inNoSeq or 0)>0 then add("incoming_without_seq","Sự kiện server→client trên đĩa không có mã để ghép",d.inNoSeq,"không thể loại trùng") end
    if (inp.incomingDropped or 0)>0 and not inp.diskRecs then add("incoming_beyond_ram","Sự kiện server→client vượt giới hạn RAM chưa ghép từ đĩa",inp.incomingDropped,"không đọc được nhật ký đĩa") end
    if inp.directHook==nil or tostring(inp.directHook):find("^hookfunction:")==nil then add("direct_calls","Lời gọi trực tiếp remote.FireServer(remote,...)",0,"hook hàm không hoạt động: có thể không được ghi") end
    add("bypass_paths","Lời gọi từ closure lấy trước khi hook cài, hoặc cơ chế gửi không qua Remote",0,"không thể quan sát từ phía client")
    add("server_side","Hành vi phía server",0,"client không thấy; mọi liên kết là suy luận từ thay đổi state quan sát được")
    local fm=inp.functionMatrix or {}
    return {schema="RUM_V11_COVERAGE_V1",session=inp.session,
        captureCoverage=plain(it.capture),coverage=plain(it.coverage),
        counts={callsTotal=#(inp.calls or {}),callsDiskOnly=disk,callsNotMeasured=notMeasured,remotesNeverCalled=#(inp.uncalled or {})},
        uncalledRemotes=plain(cap(inp.uncalled or {},200)),
        functionMatrixRef="Script_Behavior_Report.json#functionMatrix",functionMatrixCounts=plain(inp.matrixCounts),
        unverified=un,advisor=plain(it.advisor)}
end

-- Capture_Diagnostics.json: loi, trung lap, du lieu thieu, do nguyen ven cua du lieu goc, benchmark
function IN.v11Diagnostics(inp)
    inp=inp or {}
    local rep=inp.captureReport or {}
    local cp=rep.capture or {}
    local d=inp.disk or {}
    local v=inp.verify or {}
    return {schema="RUM_V11_DIAGNOSTICS_V1",session=inp.session,
        capture=plain(cp),spill=plain(rep.spill),hook=rep.hook,directHook=rep.directHook,env=plain(rep.env),
        errors={recordErrors=cp.recordErrors or 0,lastError=cp.lastError,spillFailures=rep.spill and rep.spill.failures or 0,encodeFail=rep.spill and rep.spill.encodeFail or 0,exportFailures=inp.exportFailures or 0},
        duplicates={diskDuplicatesDropped=d.dupDropped or 0,incomingDuplicatesDropped=d.inDupDropped or 0,directSkippedAsNamecallDuplicate=cp.directSkippedDup or 0},
        missing={queueDropped=rep.spill and rep.spill.queueDropped or 0,lostAfterDisable=rep.spill and rep.spill.lostAfterDisable or 0,rawCapDrops=cp.rawCapDrops or 0,rawInCapDrops=cp.rawInCapDrops or 0,
            missingSeq=d.missingSeq or 0,incomingMissingSeq=d.inMissingSeq or 0,orderViolations=d.orderViolations or 0,ramOnly=d.ramOnly or 0,diskOnly=d.diskOnly or 0,incomingDiskOnly=d.inDiskOnly or 0},
        rawCompleteness=plain(inp.completeness),clockSync=plain(inp.clockSync),analysisErrors=plain(inp.analysisErrors),
        verify=plain(v),disk=plain(d),compat=plain(inp.compat),benchmark=plain(inp.benchmark),
        note="Số liệu do chính bộ ghi đếm; 'đã xác minh' không chứng minh hook thấy mọi lần gọi."}
end

-- Do nguyen ven du lieu goc + so cai dat cat bot, de khong co mat mat am tham
function IN.v11Completeness(rawStats,exportLoss,redactions,disk,capture,spill)
    rawStats=rawStats or {}
    local f=rawStats.fidelity or {}
    local reasons={}
    if (f.truncated or 0)>0 then reasons[#reasons+1]=("%d sự kiện có tham số bị cắt dù đã mã hóa đầy đủ (xem argsTruncation)"):format(f.truncated) end
    if (f.bounded or 0)>0 then reasons[#reasons+1]=("%d sự kiện chỉ còn tham số giới hạn (không có bản đầy đủ)"):format(f.bounded) end
    if (rawStats.retBounded or 0)>0 then reasons[#reasons+1]=("%d giá trị trả về chỉ ở dạng giới hạn"):format(rawStats.retBounded) end
    for _,l in ipairs(exportLoss or {}) do if (l.count or 0)>0 and l.affectsRaw then reasons[#reasons+1]=("%s: %d"):format(l.id,l.count) end end
    if (redactions or 0)>0 then reasons[#reasons+1]=("%d giá trị nhạy cảm đã được che khi xuất"):format(redactions) end
    local sp=spill or {}
    local lost=(sp.queueDropped or 0)+(sp.encodeFail or 0)+(sp.lostAfterDisable or 0)
    if lost>0 then reasons[#reasons+1]=("%d bản ghi mất trước khi xuống đĩa"):format(lost) end
    if (capture and capture.recordErrors or 0)>0 then reasons[#reasons+1]=("%d lỗi khi ghi"):format(capture.recordErrors) end
    if (rawStats.ramOnly or 0)>0 then reasons[#reasons+1]=("%d sự kiện chỉ có trong RAM (không có trên đĩa)"):format(rawStats.ramOnly) end
    return {intact=#reasons==0,reasons=reasons,fidelity=plain(f),events=rawStats.events,
        note="intact=true nghĩa là: không có tham số bị cắt, không bị che, không mất bản ghi trước khi xuống đĩa. Hook chỉ thấy các lần gọi đi qua nó."}
end

-- Runtime benchmark: chuyen so do thuc te thanh bao cao co dieu kien, khong khang dinh nhung gi khong do duoc
function IN.v11Benchmark(inp)
    inp=inp or {}
    local cp=inp.capture or {}
    local entered=cp.hookEntered or 0
    local recorded=cp.recorded or 0
    local live={hookEntered=entered,recorded=recorded,recordErrors=cp.recordErrors or 0,
        captureRate=entered>0 and r2(recorded/entered) or nil,
        recordCostAvgMicros=(cp.recCostN or 0)>0 and r2(cp.recCostSum/cp.recCostN*1e6) or nil,recordCostMaxMicros=r2((cp.recCostMax or 0)*1e6),
        frames=cp.frames or 0,frameAvgMs=(cp.frames or 0)>0 and r2(cp.frameSum/cp.frames*1000) or nil,frameMaxMs=r2((cp.frameMax or 0)*1000),framesOver50ms=cp.framesOver50 or 0,framesOver100ms=cp.framesOver100 or 0}
    local syn=inp.synthetic
    local out={schema="RUM_V11_BENCHMARK_V1",live=live,ramKb=inp.ramKb,
        notes={"captureRate = số lần ghi thành công / số lần hook được kích hoạt; KHÔNG phải tỷ lệ so với mọi lần gọi thật của game.",
            "Chi phí/khung hình đo trong chính phiên này; không có đường cơ sở 'không có RUM' nên không chứng minh RUM không gây giật.",
            "Phần synthetic chạy pipeline mã hóa + hàng đợi + ghi tệp với dữ liệu giả, riêng khỏi nhật ký thật."}}
    if type(syn)=="table" then
        out.synthetic={records=syn.records,seconds=syn.seconds,recordsPerSecond=(syn.seconds or 0)>0 and r2(syn.records/syn.seconds) or nil,
            avgMicrosPerRecord=(syn.records or 0)>0 and r2(syn.seconds/syn.records*1e6) or nil,bytes=syn.bytes,written=syn.written,failures=syn.failures,
            ramDeltaKb=syn.ramDeltaKb,frameBaseline=syn.frameBaseline,frameUnderLoad=syn.frameUnderLoad,
            maxFrameIncreaseMs=(syn.frameBaseline and syn.frameUnderLoad) and r2((syn.frameUnderLoad.maxMs or 0)-(syn.frameBaseline.maxMs or 0)) or nil}
    else out.synthetic={status="NOT_RUN"} end
    return out
end

-- RUM_Full_Report.json: tong hop
function IN.v11Full(inp)
    inp=inp or {}
    local it=inp.intel or {}
    local files=inp.files or {}
    local allVer=#files>0
    for _,f in ipairs(files) do if f.status~="VERIFIED" then allVer=false end end
    local sb=inp.scriptBehavior
    return {schema="RUM_V11_FULL_V1",version="11.0",generatedAtUtc=inp.utc,session=plain(inp.session),mode=inp.mode,
        v11={enabled=inp.enabled,mode=inp.mode,compatReason=inp.compatReason,rolledBack=inp.rolledBack,regression=plain(inp.regression)},
        export={filesVerified=allVer,files=plain(files),redaction=plain(inp.redaction),lossLedger=plain(inp.lossLedger),
            note="Trạng thái tệp này (RUM_Full_Report.json) do bước đọc lại sau khi ghi xác nhận và hiển thị ở giao diện."},
        rawDataCompleteness=plain(inp.completeness),
        recording={verify=plain(inp.verify),disk=plain(inp.disk)},
        counts=plain(inp.counts),
        sessionComparison=plain(inp.compare),
        referenceComparison=plain(inp.reference),
        scriptBehavior=sb and {summary=plain(sb.summary),topFunctions=plain(cap(sb.functions or {},8))} or nil,
        benchmark=plain(inp.benchmark),
        analysis={smartCorrelation=plain(it.smart),schemaEvolution=plain(it.schemaEvolution),attribution=plain(it.attribution and {status=it.attribution.status,events=it.attribution.events,ambiguous=it.attribution.ambiguous}),
            behavior=plain(it.behavior and {status=it.behavior.status}),sequences=plain(it.sequences and {status=it.sequences.status}),reliability=plain(it.reliability and {level=it.reliability.level})},
        coverageAdvisor=plain(it.advisor),
        limits={"Chỉ thấy lời gọi Remote đi qua hook; phía server không quan sát được.","Mọi liên kết/quy luật là giả thuyết quan sát phía client.","Sự kiện observation=not_measured không có kết quả state đo được."}}
end


RUM.Tests.add("intel.v11 raw: header/footer doi chieu, danh dau chua do duoc, loai phien khac, via",function()
    local calls={
        {remote="G.B",clock=2,callIndex=2,seq=2,observed=true,outcome="state_changed",argsText="x",args={argc=1},via="direct",scanId="S1-001"},
        {remote="G.A",clock=1,callIndex=1,seq=1,observed=false,skipReason="rate_limited",via="namecall",scanId="S1-001"},
        {remote="G.D",clock=3,callIndex=3,seq=3,observed=false,fromDisk=true,scanId="S1-001"},
        {remote="G.X",clock=4,callIndex=4,observed=true,scanId="S9-001"},
    }
    local L,st=IN.v11Raw(calls,{{remote="G.E",t=5}},"S1",{id="S1"})
    if st.foreign~=1 or st.out~=3 or st.incoming~=1 or st.notMeasured~=2 or st.disk~=1 or st.direct~=1 or st.namecall~=1 or st.unknownVia~=1 then return false,"dem" end
    if L[1].record~="header" or L[#L].record~="footer" or L[#L].events~=4 or #L~=6 then return false,"header/footer" end
    if L[2].remote~="G.A" or L[2].notMeasuredReason~="rate_limited" or L[2].outcome~=nil or L[2].observation~="not_measured" then return false,"chua do" end
    if L[3].observation~="state_measured" or L[3].via~="direct" or L[4].notMeasuredReason~="disk_only_record_no_state_measure" or L[5].dir~="in" then return false,"dong" end
    local p=IN.plain({a=0/0,b={1,2},f=print})
    return p.a=="NaN" and p.b[2]==2 and type(p.f)=="string","plain"
end)
RUM.Tests.add("intel.v11 raw tu nhat ky dia: day du, do trung thuc tham so, loai trung/phien khac, ghep server->client",function()
    local ram={{remote="G.A",clock=1,callIndex=1,seq=1,observed=true,outcome="state_changed",args={argc=1,values={["1"]="a"}},via="direct",scanId="S1-001"},
        {remote="G.R",clock=9,callIndex=9,seq=9,observed=false,args={argc=1,lossy=true},scanId="S1-001"}}
    local recs={
        {k="out",i=1,t=1,c=1,r="G.A",m="FireServer",cl="RemoteEvent",u="S1-001",a="a",x={argc=1,values={["1"]="a"}},w="direct"},
        {k="out",i=1,t=1,c=1,r="G.A",u="S1-001"},
        {k="out",i=2,t=2,c=2,r="G.B",u="S1-001",x={argc=1,lossy=true},xf={argc=1,values={["1"]="long"}},w="namecall"},
        {k="out",i=3,t=3,c=3,r="G.C",u="S1-001",x={argc=1,lossy=true},w="namecall"},
        {k="out",i=4,t=4,c=4,r="G.F",u="S7-001",x={argc=0}},
        {k="in",i=1,t=5,r="G.E",cl="RemoteEvent",u="S1-001",x={argc=0}},
    }
    local L,st=IN.v11Raw(ram,{},"S1",{id="S1"},recs)
    if st.dupDropped~=1 or st.foreign<1 then return false,"trung/phien" end
    if st.fidelity.complete~=2 or st.fidelity.full~=1 or st.fidelity.bounded~=2 then return false,"do trung thuc "..IN.dbgStr(st.fidelity) end
    if st.disk~=4 or st.incoming~=1 or st.ramOnly~=1 then return false,"nguon "..IN.dbgStr(st) end
    local byseq={}
    for _,e in ipairs(L) do if e.record=="event" and e.dir=="out" then byseq[e.seq]=e end end
    if byseq[2].argsFidelity~="full" or byseq[2].args.values["1"]~="long" or byseq[3].argsFidelity~="bounded" then return false,"fidelity" end
    if byseq[1].observation~="state_measured" or byseq[1].source~="disk+ram" or byseq[3].observation~="not_measured" then return false,"do/ghep" end
    return L[#L].events==#L-2,"footer"
end)
RUM.Tests.add("intel.plain: moi lan cat do sau / so phan tu deu duoc dem, khong cat am tham",function()
    IN.plainReset()
    local deep={}
    local cur=deep
    for i=1,60 do cur.x={};cur=cur.x end
    local big={}
    for i=1,25000 do big[i]=i end
    local p1=IN.plain(deep)
    local p2=IN.plain(big)
    local s=IN.plainStats()
    IN.plainReset()
    return s.depth>=1 and s.elems==5000 and #p2==20001 and type(p1)=="table","dem cat "..IN.dbgStr(s)
end)
RUM.Tests.add("intel.recFidelity: complete / full / truncated / bounded / none",function()
    return IN.recFidelity({x={argc=0}})=="complete" and IN.recFidelity({x={lossy=true}})=="bounded" and IN.recFidelity({x={lossy=true},xf={argc=1}})=="full"
        and IN.recFidelity({x={lossy=true},xf={truncated={"depth"}}})=="truncated" and IN.recFidelity({})=="none","fidelity"
end)
RUM.Tests.add("intel.diskMerge: ghep server->client tu dia, loai trung, thu tu, khoang trong ma",function()
    local recs={
        {k="in",i=1,t=1,r="G.E",x={argc=0}},{k="in",i=1,t=1,r="G.E",x={argc=0}},{k="in",i=3,t=3,r="G.E",x={argc=0}},{k="in",i=2,t=2,r="G.E",x={argc=0},xf={truncated={"depth"}}},{k="in",t=9,r="G.N"},
        {k="out",i=1,r="G.A",c=1,x={argc=0}},{k="out",i=2,r="G.A",c=2,x={argc=0}}}
    local m=IN.diskMerge({},recs,{ramIncoming={{seq=1}}})
    local s=m.stats
    return s.inDupDropped==1 and s.inOrderViolations==1 and s.inNoSeq==1 and s.inDiskOnly==2 and s.inMatched==1 and s.inTruncated==0 and #m.incoming==2 and s.fidelity.truncated==1 and s.maxKeep==150000,"incoming "..IN.dbgStr(s)
end)
RUM.Tests.add("intel.v11 script behavior: chu trinh, ket qua, do tin cay, bang da chay / chua chay co bang chung",function()
    local calls={}
    for i=1,12 do calls[#calls+1]={remote="G.Collect",seq=i,callIndex=i,clock=i*2,observed=true,outcome="state_changed",stateDiff={Coins={before=1,after=2}},argsText="x",trigger={kind="click"},caller={script="S.A"}} end
    for i=1,4 do calls[#calls+1]={remote="G.Blind",seq=20+i,callIndex=20+i,clock=100+i*i*3,observed=false} end
    local r=IN.v11ScriptBehavior({session="S",calls=calls,known={"G.Collect","G.Blind","G.Never"},intel={smart={links={{remote="G.Collect",key="Coins",score=0.9,level="HIGH"}}}}})
    local f1,f2
    for _,f in ipairs(r.functions) do if f.remote=="G.Collect" then f1=f elseif f.remote=="G.Blind" then f2=f end end
    if not f1 or not f2 then return false,"thieu ham" end
    if f1.cycle.kind~="periodic" or f1.cycle.period~=2 or f1.successRate~=1 or f1.functionGuess~="reward" or f1.confidence.level~="HIGH" then return false,"chu trinh "..IN.dbgStr(f1.cycle) end
    if f2.measured~=0 or f2.confidence.level~="LOW" or f2.successRate~=nil then return false,"khong do" end
    local st={}
    for _,m in ipairs(r.functionMatrix) do st[m.remote]=m.status end
    return st["G.Collect"]=="exercised_measured" and st["G.Blind"]=="exercised_unmeasured" and st["G.Never"]=="not_exercised" and r.summary.matrix.not_exercised==1,"bang"
end)
RUM.Tests.add("intel.reference: nhat ky chuan - thieu/ngoai du kien/lech; khong co thi bao NO_REFERENCE",function()
    local function rep(sr,period,keys,extra)
        local fs={{remote="G.A",calls=10,measured=10,successRate=sr,cycle={kind=period and "periodic" or "irregular_player_driven",period=period},stateKeysChanged=keys}}
        if extra then fs[#fs+1]={remote=extra,calls=3,measured=3,cycle={kind="too_few"},stateKeysChanged={}} end
        return {functions=fs}
    end
    local ref=IN.referenceBuild(rep(1,2,{{name="Coins"}},"G.Gone"),{},123,"S0","t")
    if IN.referenceCompare(nil,rep(1,2,{}),{}).status~="NO_REFERENCE" then return false,"khong chuan" end
    local same=IN.referenceCompare(ref,rep(1,2,{{name="Coins"}},"G.Gone"),{})
    if same.status~="COMPARED" or same.totals.missing~=0 or same.totals.deviations~=0 or same.conformance~=1 then return false,"giong "..IN.dbgStr(same.totals) end
    local cmp=IN.referenceCompare(ref,rep(0.2,5,{{name="Gems"}}),{})
    local txt=table.concat(cmp.deviations[1].deviations," | ")
    return cmp.totals.missing==1 and cmp.missing[1].remote=="G.Gone" and cmp.totals.deviations==1 and txt:find("chu kỳ",1,true)~=nil and txt:find("Gems",1,true)~=nil and txt:find("Coins",1,true)~=nil and txt:find("20%",1,true)~=nil,"lech "..txt
end)
RUM.Tests.add("intel.v11 benchmark + completeness: chi so do that, khong chia cho 0, khong bao nguyen ven khi bi cat/che/mat",function()
    local b=IN.v11Benchmark({capture={hookEntered=100,recorded=98,recCostN=98,recCostSum=0.0098,recCostMax=0.001,frames=200,frameSum=3.2,frameMax=0.05,framesOver50=1,framesOver100=0},ramKb=1234,
        synthetic={records=1000,seconds=0.5,bytes=1000,written=1000,failures=0,frameBaseline={maxMs=20},frameUnderLoad={maxMs=26}}})
    if b.live.captureRate~=0.98 or b.live.recordCostAvgMicros~=100 or b.live.frameAvgMs~=16 or b.synthetic.recordsPerSecond~=2000 or b.synthetic.maxFrameIncreaseMs~=6 then return false,"so do "..IN.dbgStr(b.live) end
    local z=IN.v11Benchmark({capture={}})
    if z.live.captureRate~=nil or z.live.recordCostAvgMicros~=nil or z.synthetic.status~="NOT_RUN" then return false,"khong do" end
    local ok=IN.v11Completeness({fidelity={complete=5},events=5},{},0,{},{})
    local bad=IN.v11Completeness({fidelity={complete=3,truncated=1,bounded=1},events=5,ramOnly=1,retBounded=1},{{id="plain_depth",count=2,affectsRaw=true}},4,{},{recordErrors=1},{queueDropped=2})
    return ok.intact==true and bad.intact==false and #bad.reasons==8,"nguyen ven "..#bad.reasons
end)

RUM.Tests.add("intel.v11 timeline: hanh dong + remote + state tren cung truc, cat bot cu nhat",function()
    local calls={{remote="G.A",clock=10,callIndex=1,observed=true,outcome="state_changed",trigger={kind="click",label="Btn",ageSeconds=0.5}}}
    local ST={log={{c=10.2,k="Coins",from=1,to=2},{c=3,k="Old",from=0,to=1}}}
    local T=IN.v11Timeline(calls,ST,{},"S")
    if #T.events~=4 or T.events[1].kind~="state" or T.events[2].kind~="action" or T.events[3].kind~="remote" or T.events[4].kind~="state" then return false,"thu tu" end
    if T.counts.remote~=1 or T.counts.action~=1 or T.counts.state~=2 then return false,"dem" end
    local T2=IN.v11Timeline(calls,ST,{},"S",{maxEvents=2})
    return #T2.events==2 and T2.truncatedOldest==2 and T2.events[2].kind=="state","cat"
end)
RUM.Tests.add("intel.v11 session compare: mon moi/thieu/thay doi, so voi phien truoc, khong lan phien",function()
    local function mk(n,key,extra)
        local c={}
        for i=1,n do c[#c+1]={remote="G.Buy",observed=true,outcome="state_changed",stateDiff={[key]={before=1,after=2}}} end
        if extra then for i=1,3 do c[#c+1]={remote=extra,observed=true,outcome="no_change"} end end
        return c
    end
    local L={}
    local r1=IN.sessionCompare(L,"S1",1,mk(6,"Coins","G.Old"))
    if r1.status~="BASELINE" then return false,"moc" end
    local r1b=IN.sessionCompare(L,"S1",1,mk(6,"Coins","G.Old"))
    if r1b.status~="BASELINE" then return false,"cung phien khong so voi chinh no" end
    local r2_=IN.sessionCompare(L,"S2",1,mk(18,"Gems","G.New"))
    if r2_.status~="OBSERVED_DIFF" or r2_.previousSession~="S1" then return false,"diff" end
    if r2_.totals.new~=1 or r2_.newRemotes[1].remote~="G.New" or r2_.totals.missing~=1 or r2_.missingRemotes[1].remote~="G.Old" then return false,"moi/thieu" end
    local txt=table.concat(r2_.changed[1].changes," | ")
    return r2_.changed[1].remote=="G.Buy" and txt:find("18",1,true)~=nil and txt:find("Gems",1,true)~=nil and txt:find("Coins",1,true)~=nil and IN.sessionCompare(nil,"S",1,{}).status=="NO_LEDGER","thay doi "..txt
end)
RUM.Tests.add("intel.v11 coverage/diagnostics/full: danh dau chua xac minh, dem loi/trung/thieu, tong hop",function()
    local calls={{remote="G.A",observed=false,skipReason="rate_limited"},{remote="G.B",observed=true},{remote="G.C",observed=false,fromDisk=true}}
    local cov=IN.v11Coverage({session="S",intel={},calls=calls,uncalled={"G.Z"},verify={status="INCOMPLETE"},incomingDropped=3,directHook="hookfunction loi"})
    local ids={} for _,u in ipairs(cov.unverified) do ids[u.id]=u end
    if not ids.calls_not_measured or ids.calls_not_measured.count~=2 or not ids.remotes_never_called or not ids.recording_not_verified or not ids.incoming_beyond_ram or not ids.direct_calls or not ids.bypass_paths or not ids.server_side then return false,"unverified" end
    if cov.counts.callsDiskOnly~=1 then return false,"dem" end
    local dg=IN.v11Diagnostics({session="S",captureReport={capture={recordErrors=2,directSkippedDup=5,rawCapDrops=7},spill={failures=1,queueDropped=4}},disk={dupDropped=3,missingSeq=2},verify={status="INCOMPLETE"}})
    if dg.errors.recordErrors~=2 or dg.duplicates.diskDuplicatesDropped~=3 or dg.duplicates.directSkippedAsNamecallDuplicate~=5 or dg.missing.queueDropped~=4 or dg.missing.missingSeq~=2 or dg.missing.rawCapDrops~=7 then return false,"diag" end
    local full=IN.v11Full({files={{name="a",status="VERIFIED"},{name="b",status="FAILED"}},intel={},mode="V11"})
    local ok=IN.v11Full({files={{name="a",status="VERIFIED"}},intel={}})
    return full.export.filesVerified==false and ok.export.filesVerified==true and full.schema=="RUM_V11_FULL_V1","tong hop"
end)


-- ---------- 17) REMOTE SAU: vai tro tham so, request->response, phu thuoc, vai tro remote, rate limit, gia tri->ket qua, phan bo, baseline nhieu phien, dossier ----------
do
    local SUCC="state_changed"
    local function sortedCalls(calls)
        local list={}
        for _,c in ipairs(calls or {}) do
            if type(c)=="table" and c.remote~=nil and (tonumber(c.clock) or tonumber(c.t)) and c.synthetic~=true and c.via~="fuzz_replay" then list[#list+1]=c end
        end
        table.sort(list,function(a,b) local x,y=ck(a),ck(b) if x~=y then return x<y end return tostring(a.callIndex or a.seq)<tostring(b.callIndex or b.seq) end)
        return list
    end
    local function median(t)
        if #t==0 then return nil end
        local s={}
        for i,v in ipairs(t) do s[i]=v end
        table.sort(s)
        return s[math.ceil(#s/2)]
    end
    local function pct(t,p)
        if #t==0 then return nil end
        local s={}
        for i,v in ipairs(t) do s[i]=v end
        table.sort(s)
        return s[math.max(1,math.min(#s,math.ceil(#s*p)))]
    end
    local function rnd3(x) if x==nil then return nil end return math.floor(x*1000+0.5)/1000 end
    -- lam phang tham so da ma hoa thanh path -> gia tri vo huong (so/chuoi/bool/instance)
    local function flatArgs(c)
        local out={}
        local vals=type(c.args)=="table" and c.args.values
        if type(vals)~="table" then return out end
        local function walk(p,v,d)
            local t=type(v)
            if t=="number" then if v==v and v~=math.huge and v~=-math.huge then out[p]=v end
            elseif t=="string" or t=="boolean" then out[p]=v
            elseif t=="table" then
                local ty=v._t
                if ty=="Instance" or v.type=="InstanceRef" then out[p]="inst:"..tostring(v.id or v.path or "?")
                elseif ty=="string" and v.value then out[p]=v.value
                elseif ty=="array" and type(v.items)=="table" then
                    out[p..".len"]=v.length or #v.items
                    if d<4 then for i=1,math.min(3,#v.items) do walk(p.."["..i.."]",v.items[i],d+1) end end
                elseif ty=="table" and type(v.fields)=="table" then
                    if d<4 then for k,x in pairs(v.fields) do walk(p.."."..tostring(k),x,d+1) end end
                elseif type(v.x)=="number" and type(v.y)=="number" then
                    out[p]="vec("..tostring(rnd3(v.x))..","..tostring(rnd3(v.y))..(type(v.z)=="number" and (","..tostring(rnd3(v.z))) or "")..")"
                end
            end
        end
        for k,v in pairs(vals) do walk("a"..tostring(k),v,0) end
        return out
    end
    IN.flatArgs=flatArgs
    local function groupByRemote(list)
        local by,order={}, {}
        for _,c in ipairs(list) do
            local rm=tostring(c.remote)
            local l=by[rm]
            if not l then l={};by[rm]=l;order[#order+1]=rm end
            l[#l+1]=c
        end
        table.sort(order,function(a,b) if #by[a]~=#by[b] then return #by[a]>#by[b] end return a<b end)
        return by,order
    end
    -- duong dan co ten nhay cam: khong dua gia tri mau/khoang vao bao cao
    local SENS={"pass","token","secret","apikey","api_key","auth","cookie","session","credential","private"}
    local function sens(path)
        local l=tostring(path):lower()
        for _,w in ipairs(SENS) do if l:find(w,1,true) then return true end end
        return false
    end
    IN.sensitivePath=sens
    local DYN={counter=true,timestamp_like=true,token_or_signature=true}
    local function classify(vals)
        local n=#vals
        if n==0 then return "none",{} end
        local nums,strs,bools,mixed=0,0,0,false
        local d,nd={}, 0
        for _,v in ipairs(vals) do
            local t=type(v)
            if t=="number" then nums=nums+1 elseif t=="string" then strs=strs+1 else bools=bools+1 end
            local k=tostring(v)
            if not d[k] then d[k]=true;nd=nd+1 end
        end
        local kinds=(nums>0 and 1 or 0)+(strs>0 and 1 or 0)+(bools>0 and 1 or 0)
        if kinds>1 then mixed=true end
        local info={n=n,distinct=nd}
        if n<3 then return "insufficient",info end
        if mixed then return "mixed",info end
        if nd==1 then return "constant",info end
        if nums==n then
            local mn,mx,inc,allInt=vals[1],vals[1],0,true
            for i,v in ipairs(vals) do
                if v<mn then mn=v end
                if v>mx then mx=v end
                if v~=math.floor(v) then allInt=false end
                if i>1 and v>vals[i-1] then inc=inc+1 end
            end
            info.min,info.max,info.integer=mn,mx,allInt
            if n>=4 and inc/(n-1)>=0.9 and nd>=n*0.9 then
                if mn>=1e8 then return "timestamp_like",info end
                return "counter",info
            end
            if nd<=8 and n>=2*nd then return "enum",info end
            if allInt then return "id_or_quantity",info end
            return "range_numeric",info
        end
        if bools==n then return "flag",info end
        local isInst,sumLen,hexLike=0,0,0
        for _,v in ipairs(vals) do
            if type(v)=="string" then
                if v:sub(1,5)=="inst:" then isInst=isInst+1 end
                sumLen=sumLen+#v
                if #v>=16 and v:match("^[%w%+/=_%-]+$") then hexLike=hexLike+1 end
            end
        end
        if isInst==n then return (nd<=8 and n>=2*nd) and "instance_ref_few" or "instance_ref",info end
        if n>=4 and nd>=n*0.9 and hexLike>=n*0.8 then return "token_or_signature",info end
        if nd<=8 and n>=2*nd then return "enum",info end
        if nd>=n*0.9 then return "free_text_or_id",info end
        return "id_string",info
    end
    -- P0.1/P0.2: vai tro tung tham so + phat hien tham so dong (khong the replay nguyen xi)
    function IN.argRoles(calls,opts)
        opts=opts or {}
        local list=sortedCalls(calls)
        local by,order=groupByRemote(list)
        local out,omitted={}, 0
        for i,rm in ipairs(order) do
            if i>(opts.maxRemotes or 200) then omitted=omitted+1
            else
                local l=by[rm]
                local series,paths={}, {}
                local capped=false
                for _,c in ipairs(l) do
                    for p,v in pairs(flatArgs(c)) do
                        local s=series[p]
                        if not s then s={};series[p]=s;paths[#paths+1]=p end
                        if #s<2000 then s[#s+1]=v else capped=true end
                    end
                end
                table.sort(paths)
                local params,dyn={}, {}
                for _,p in ipairs(paths) do
                    local role,info=classify(series[p])
                    local ex,typed={}, {}
                    local seen={}
                    for _,v in ipairs(series[p]) do
                        local k=tostring(v)
                        if not seen[k] and #ex<3 then
                            seen[k]=true;ex[#ex+1]=k:sub(1,24)
                            if type(v)~="string" or (v:sub(1,5)~="inst:" and v:sub(1,4)~="vec(" and #v<=64) then typed[#typed+1]=v end
                        end
                    end
                    local row={path=p,role=role,dynamic=DYN[role] or nil,samples=info.n,distinct=info.distinct,min=info.min,max=info.max,examples=ex,valuesObserved=typed,
                        presence=r2(math.min(1,#series[p]/#l))}
                    if role=="insufficient" then row.limit="dưới 3 mẫu" end
                    if sens(p) then row.sensitive=true;row.examples={"[ẩn]"};row.valuesObserved={};row.min=nil;row.max=nil end
                    params[#params+1]=row
                    if DYN[role] then dyn[#dyn+1]=p end
                end
                out[rm]={remote=rm,calls=#l,params=cap(params,60),paramTotal=#params,dynamicPaths=dyn,replayableExact=(#dyn==0),
                    samplesCapped=capped or nil,
                    note=#dyn>0 and "Có tham số đổi theo thời gian/đếm/chữ ký: gọi lại nguyên xi có thể bị server từ chối." or (#l<4 and "Dưới 4 lần gọi: vai trò tham số chưa đáng tin." or nil)}
            end
        end
        return {remotes=out,omittedRemotes=omitted}
    end
    -- P1.4: ghep request -> response (server->client, hoac gia tri tra ve cua InvokeServer) theo thoi gian
    function IN.pairResponses(calls,incoming,opts)
        opts=opts or {}
        local W=opts.window or 3
        local list=sortedCalls(calls)
        local by,order=groupByRemote(list)
        local ins={}
        local nIn=0
        for _,e in ipairs(incoming or {}) do
            local t=type(e)=="table" and tonumber(e.clock)
            if t and e.remote~=nil then
                local rm=tostring(e.remote)
                local l=ins[rm]
                if not l then l={};ins[rm]=l end
                l[#l+1]=t
                nIn=nIn+1
            end
        end
        local inNames={}
        for rm,l in pairs(ins) do table.sort(l);inNames[#inNames+1]=rm end
        table.sort(inNames,function(a,b) if #ins[a]~=#ins[b] then return #ins[a]>#ins[b] end return a<b end)
        local function firstAfter(l,t)
            local lo,hi=1,#l
            local ans
            while lo<=hi do
                local mid=math.floor((lo+hi)/2)
                if l[mid]>t then ans=mid;hi=mid-1 else lo=mid+1 end
            end
            return ans
        end
        local res={}
        for ai,a in ipairs(order) do
            if ai>60 then break end
            local la=by[a]
            local entry={remote=a,calls=#la,invoke=nil,responses={}}
            local durs,rets={}, 0
            for _,c in ipairs(la) do
                if c.method=="InvokeServer" or c.className=="RemoteFunction" then
                    if c.retText~=nil or c.ret~=nil then rets=rets+1 end
                    if tonumber(c.invokeSeconds) then durs[#durs+1]=tonumber(c.invokeSeconds) end
                end
            end
            if rets>0 or #durs>0 then
                entry.invoke={withReturn=rets,measuredDurations=#durs,medianSeconds=rnd3(median(durs)),p95Seconds=rnd3(pct(durs,0.95))}
            end
            local cands={}
            for bi,b in ipairs(inNames) do
                if bi>60 then break end
                local lb=ins[b]
                local hits,lat,rev=0,{}, 0
                for _,c in ipairs(la) do
                    local t=ck(c)
                    local ix=firstAfter(lb,t)
                    if ix and lb[ix]-t<=W then hits=hits+1;lat[#lat+1]=lb[ix]-t end
                end
                if hits>=3 and hits/#la>=0.6 then
                    -- do dac hieu: bao nhieu su kien b co mot loi goi a ngay truoc
                    local la_t={}
                    for _,c in ipairs(la) do la_t[#la_t+1]=ck(c) end
                    for _,t in ipairs(lb) do
                        local ix=firstAfter(la_t,t-W-1e-9)
                        if ix and la_t[ix]<t then rev=rev+1 end
                    end
                    cands[#cands+1]={remote=b,hits=hits,support=r2(hits/#la),specificity=r2(rev/#lb),medianLatency=rnd3(median(lat)),p95Latency=rnd3(pct(lat,0.95)),
                        sameRemote=(a==b) or nil}
                end
            end
            table.sort(cands,function(x,y) local sx,sy=x.support*x.specificity,y.support*y.specificity if sx~=sy then return sx>sy end return x.remote<y.remote end)
            entry.responses=cap(cands,3)
            for _,cd in ipairs(entry.responses) do
                cd.confidence=(cd.hits>=8 and cd.specificity>=0.6) and "MEDIUM" or "LOW"
            end
            if entry.invoke or #entry.responses>0 then res[a]=entry end
        end
        return {remotes=res,windowSeconds=W,incomingEvents=nIn,
            note="Ghép theo thời gian (tương quan): sự kiện server→client xuất hiện trong cửa sổ sau lời gọi. Không chứng minh quan hệ nhân quả."}
    end
    -- P1.5: do thi phu thuoc giua remote + dieu kien state
    function IN.remoteDeps(calls,opts)
        opts=opts or {}
        local W=opts.window or 5
        local list=sortedCalls(calls)
        local trunc=0
        if #list>(opts.maxEvents or 20000) then
            trunc=#list-(opts.maxEvents or 20000)
            local keep={}
            for i=trunc+1,#list do keep[#keep+1]=list[i] end
            list=keep
        end
        local by,order=groupByRemote(list)
        local total={}
        for rm,l in pairs(by) do total[rm]=#l end
        local pair,gaps={}, {}
        for j,c in ipairs(list) do
            local b=tostring(c.remote)
            local tj=ck(c)
            local seen,k={}, j-1
            local steps=0
            while k>=1 and steps<40 do
                local p=list[k]
                local d=tj-ck(p)
                if d>W then break end
                local a=tostring(p.remote)
                if a~=b and not seen[a] then
                    seen[a]=true
                    local key=a.."\n"..b
                    pair[key]=(pair[key] or 0)+1
                    local g=gaps[key]
                    if not g then g={};gaps[key]=g end
                    if #g<200 then g[#g+1]=d end
                end
                k=k-1;steps=steps+1
            end
        end
        local first={}
        for _,c in ipairs(list) do local rm=tostring(c.remote);if not first[rm] then first[rm]=ck(c) end end
        local edges={}
        for key,hits in pairs(pair) do
            local a,b=key:match("^(.-)\n(.*)$")
            local support=hits/total[b]
            if hits>=3 and support>=0.7 then
                local e={from=a,to=b,hits=hits,support=r2(support),medianGap=rnd3(median(gaps[key])),fromCalls=total[a],toCalls=total[b],
                    confidence=(hits>=8 and support>=0.9) and "MEDIUM" or "LOW"}
                if support>=0.999 and hits>=5 and first[a] and first[b] and first[a]<=first[b] then e.unlockCandidate=true end
                edges[#edges+1]=e
            end
        end
        table.sort(edges,function(x,y) if x.support~=y.support then return x.support>y.support end if x.hits~=y.hits then return x.hits>y.hits end return (x.from..x.to)<(y.from..y.to) end)
        -- loai tru nhau: hai remote hoat dong cung doan thoi gian nhung khong bao gio ke nhau
        local excl={}
        local act={}
        for _,rm in ipairs(order) do if total[rm]>=6 and #act<25 then act[#act+1]=rm end end
        for i=1,#act do
            for j=i+1,#act do
                local a,b=act[i],act[j]
                local la,lb=by[a],by[b]
                local a0,a1,b0,b1=ck(la[1]),ck(la[#la]),ck(lb[1]),ck(lb[#lb])
                local ov=math.min(a1,b1)-math.max(a0,b0)
                local spanMin=math.min(a1-a0,b1-b0)
                if spanMin>0 and ov/spanMin>=0.5 and (pair[a.."\n"..b] or 0)==0 and (pair[b.."\n"..a] or 0)==0 then
                    excl[#excl+1]={a=a,b=b,callsA=#la,callsB=#lb,overlapShare=r2(ov/spanMin),confidence="LOW"}
                end
            end
        end
        -- dieu kien state (preState) tu cac lan do duoc: thanh cong vs that bai
        local conds={}
        for _,rm in ipairs(order) do
            local ok,bad={}, {}
            for _,c in ipairs(by[rm]) do
                if c.observed==true and type(c.preState)=="table" then
                    local isOk=c.outcome==SUCC
                    for k,v in pairs(c.preState) do
                        if type(v)=="number" then
                            local t=isOk and ok or bad
                            local s=t[k]
                            if not s then s={};t[k]=s end
                            s[#s+1]=v
                        end
                    end
                end
            end
            for k,so in pairs(ok) do
                local sb=bad[k]
                if sb and #so>=3 and #sb>=3 then
                    local mo,xo,mb,xb=math.huge,-math.huge,math.huge,-math.huge
                    for _,v in ipairs(so) do if v<mo then mo=v end if v>xo then xo=v end end
                    for _,v in ipairs(sb) do if v<mb then mb=v end if v>xb then xb=v end end
                    if xb<mo then conds[#conds+1]={remote=rm,key=k,op=">=",threshold=mo,okN=#so,failN=#sb,failMax=xb,confidence=(#so>=6 and #sb>=6) and "MEDIUM" or "LOW"}
                    elseif mb>xo then conds[#conds+1]={remote=rm,key=k,op="<=",threshold=xo,okN=#so,failN=#sb,failMin=mb,confidence=(#so>=6 and #sb>=6) and "MEDIUM" or "LOW"} end
                end
            end
        end
        table.sort(conds,function(x,y) if x.remote~=y.remote then return x.remote<y.remote end return x.key<y.key end)
        local inN,outN={}, {}
        for _,e in ipairs(edges) do outN[e.from]=(outN[e.from] or 0)+1;inN[e.to]=(inN[e.to] or 0)+1 end
        return {windowSeconds=W,edges=cap(edges,200),edgeTotal=#edges,exclusion=cap(excl,15),exclusionTotal=#excl,stateConditions=cap(conds,100),stateConditionTotal=#conds,
            eventsTruncatedOldest=trunc,inDegree=inN,outDegree=outN,
            note="A→B nghĩa là trước ≥70% lần gọi B có một lần gọi A trong cửa sổ; là tương quan thứ tự, không phải bằng chứng A mở khóa B. Điều kiện state chỉ lấy từ lần gọi đã đo được."}
    end
    -- P1.7: gioi han toc do / cooldown
    function IN.rateLimits(calls,opts)
        local list=sortedCalls(calls)
        local by,order=groupByRemote(list)
        local out={}
        for _,rm in ipairs(order) do
            local l=by[rm]
            if #l>=6 then
                local succ,intervals,failIv,okIv={}, {}, {}, {}
                for i=2,#l do
                    local d=ck(l[i])-ck(l[i-1])
                    if l[i].observed==true then
                        if l[i].outcome==SUCC then okIv[#okIv+1]=d elseif l[i].outcome=="failure_message" then failIv[#failIv+1]=d end
                    end
                end
                -- toc do toi da trong cua so 1 giay
                local maxPerSec,firstFailRate=0,nil
                local lo=1
                for i=1,#l do
                    while ck(l[i])-ck(l[lo])>1 do lo=lo+1 end
                    local cnt=i-lo+1
                    if cnt>maxPerSec then maxPerSec=cnt end
                    if l[i].observed==true and l[i].outcome=="failure_message" then
                        if not firstFailRate or cnt<firstFailRate then firstFailRate=cnt end
                    end
                end
                local row={remote=rm,calls=#l,maxCallsPerSecond=maxPerSec}
                local found=false
                if #okIv>=4 then
                    local mn=math.huge
                    for _,v in ipairs(okIv) do if v<mn then mn=v end end
                    row.minSuccessInterval=rnd3(mn);row.medianSuccessInterval=rnd3(median(okIv))
                    found=true
                end
                if #failIv>=1 then
                    local fmax=-math.huge
                    for _,v in ipairs(failIv) do if v>fmax then fmax=v end end
                    row.failureIntervals=#failIv;row.maxFailureInterval=rnd3(fmax)
                    if row.minSuccessInterval and fmax<row.minSuccessInterval then
                        row.cooldownCandidate={between={rnd3(fmax),row.minSuccessInterval},basis="mọi lần thất bại đến sớm hơn mọi lần thành công liên tiếp"}
                    end
                    found=true
                end
                if firstFailRate and firstFailRate>=2 then row.rateThresholdCandidate={failureAtCallsPerSecond=firstFailRate,maxCallsPerSecondSeen=maxPerSec} found=true end
                if found then
                    row.confidence=((#okIv+#failIv)>=12 and row.cooldownCandidate) and "MEDIUM" or "LOW"
                    row.note=row.cooldownCandidate and "Cooldown ước lượng từ khoảng cách giữa các lần gọi; ứng viên, chưa kiểm chứng bằng thử nghiệm." or "Chỉ có cận quan sát (khoảng cách nhỏ nhất đã thấy thành công), chưa thấy lần bị từ chối vì gọi quá nhanh."
                    out[#out+1]=row
                end
            end
        end
        table.sort(out,function(a,b) return a.remote<b.remote end)
        return {remotes=out,note="Giới hạn tốc độ là giả thuyết từ khoảng cách các lần gọi và kết quả đo được; không thấy phía server."}
    end
    -- B7: gia tri tham so -> ket qua
    function IN.argOutcome(calls,opts)
        local list=sortedCalls(calls)
        local by,order=groupByRemote(list)
        local out={}
        for _,rm in ipairs(order) do
            local meas={}
            for _,c in ipairs(by[rm]) do if c.observed==true then meas[#meas+1]=c end end
            if #meas>=8 then
                local perPath={}
                for _,c in ipairs(meas) do
                    local ok=c.outcome==SUCC
                    for p,v in pairs(flatArgs(c)) do
                        local s=perPath[p]
                        if not s then s={vals={},nd=0,nums={}};perPath[p]=s end
                        local k=tostring(v)
                        local g=s.vals[k]
                        if not g and s.nd<40 then g={n=0,ok=0};s.vals[k]=g;s.nd=s.nd+1 end
                        if g then g.n=g.n+1;if ok then g.ok=g.ok+1 end end
                        if type(v)=="number" then s.nums[#s.nums+1]={v,ok} end
                    end
                end
                local rows={}
                local paths={}
                for p in pairs(perPath) do paths[#paths+1]=p end
                table.sort(paths)
                for _,p in ipairs(paths) do
                    local s=perPath[p]
                    if s.nd>=2 and s.nd<=40 and not sens(p) then
                        local vs={}
                        for k,g in pairs(s.vals) do vs[#vs+1]={value=k:sub(1,30),n=g.n,ok=g.ok,rate=r2(g.ok/g.n)} end
                        table.sort(vs,function(a,b) if a.n~=b.n then return a.n>b.n end return a.value<b.value end)
                        local discr=false
                        local hi,lo=false,false
                        for _,v in ipairs(vs) do if v.n>=3 then if v.rate>=0.8 then hi=true end if v.rate<=0.2 then lo=true end end end
                        discr=hi and lo
                        local row={path=p,values=cap(vs,10),distinctValues=s.nd,discriminating=discr or nil}
                        if #s.nums>=8 then
                            local mo,xo,mb,xb=math.huge,-math.huge,math.huge,-math.huge
                            local no,nb=0,0
                            for _,x in ipairs(s.nums) do
                                if x[2] then no=no+1;if x[1]<mo then mo=x[1] end if x[1]>xo then xo=x[1] end
                                else nb=nb+1;if x[1]<mb then mb=x[1] end if x[1]>xb then xb=x[1] end end
                            end
                            if no>=3 and nb>=3 then
                                if xb<mo then row.thresholdCandidate={op=">=",value=mo,okN=no,failN=nb}
                                elseif mb>xo then row.thresholdCandidate={op="<=",value=xo,okN=no,failN=nb} end
                            end
                        end
                        if discr or row.thresholdCandidate then rows[#rows+1]=row end
                    end
                end
                if #rows>0 then out[rm]={remote=rm,measured=#meas,findings=cap(rows,8)} end
            end
        end
        return {remotes=out,note="Giá trị→kết quả là tương quan trên các lần đo được (cần ≥3 mẫu mỗi giá trị); ngưỡng chỉ là ứng viên."}
    end
    -- B8: phan bo + bat thuong
    function IN.argDist(calls,opts)
        local list=sortedCalls(calls)
        local by,order=groupByRemote(list)
        local out={}
        for i,rm in ipairs(order) do
            if i>(opts and opts.maxRemotes or 150) then break end
            local l=by[rm]
            if #l>=8 then
                local series={}
                local callIdx={}
                for ci,c in ipairs(l) do
                    for p,v in pairs(flatArgs(c)) do
                        local s=series[p]
                        if not s then s={};series[p]=s end
                        if #s<2000 then s[#s+1]=v;callIdx[#s]=nil end
                    end
                end
                local paths={}
                for p in pairs(series) do paths[#paths+1]=p end
                table.sort(paths)
                local dists,anom={}, {}
                for _,p in ipairs(paths) do
                    local s=series[p]
                    local allNum=true
                    local skipP=sens(p)
                    for _,v in ipairs(s) do if type(v)~="number" then allNum=false break end end
                    if skipP then
                        -- ten nhay cam: khong thong ke gia tri
                    elseif allNum and #s>=8 then
                        local sorted={}
                        for k,v in ipairs(s) do sorted[k]=v end
                        table.sort(sorted)
                        local mn,mx=sorted[1],sorted[#sorted]
                        if mx>mn then
                            local bins={0,0,0,0,0,0,0,0}
                            for _,v in ipairs(s) do
                                local b=math.min(8,math.floor((v-mn)/(mx-mn)*8)+1)
                                bins[b]=bins[b]+1
                            end
                            dists[#dists+1]={path=p,kind="numeric",min=mn,max=mx,median=sorted[math.ceil(#sorted/2)],bins=bins}
                            local q1,q3=sorted[math.max(1,math.floor(#sorted*0.25))],sorted[math.max(1,math.ceil(#sorted*0.75))]
                            local iqr=q3-q1
                            if iqr>0 then
                                local outl={}
                                for k,v in ipairs(s) do if (v<q1-3*iqr or v>q3+3*iqr) and #outl<5 then outl[#outl+1]={index=k,value=v} end end
                                if #outl>0 then anom[#anom+1]={path=p,kind="numeric_outlier",examples=outl,basis="ngoài 3×IQR"} end
                            end
                        end
                    else
                        local cnt,nd={}, 0
                        for _,v in ipairs(s) do local k=tostring(v):sub(1,30);if not cnt[k] then cnt[k]=0;nd=nd+1 end cnt[k]=cnt[k]+1 end
                        if nd>=2 and nd<=500 then
                            local top={}
                            for k,n in pairs(cnt) do top[#top+1]={value=k,n=n} end
                            table.sort(top,function(a,b) if a.n~=b.n then return a.n>b.n end return a.value<b.value end)
                            dists[#dists+1]={path=p,kind="categorical",distinct=nd,top=cap(top,8)}
                            if #s>=20 and nd>=3 and nd<=12 then
                                local rare={}
                                for _,t in ipairs(top) do if t.n==1 and #rare<5 then rare[#rare+1]=t.value end end
                                if #rare>0 then anom[#anom+1]={path=p,kind="rare_value",examples=rare,basis="xuất hiện 1 lần trong "..#s.." mẫu"} end
                            end
                        end
                    end
                end
                -- cum goi nhanh
                local bursts={}
                local lo=1
                for k=1,#l do
                    while ck(l[k])-ck(l[lo])>1 do lo=lo+1 end
                    if k-lo+1>=6 and (#bursts==0 or ck(l[lo])-bursts[#bursts].at>1) and #bursts<3 then bursts[#bursts+1]={at=r2(ck(l[lo])),calls=k-lo+1,windowSeconds=1} end
                end
                if #bursts>0 then anom[#anom+1]={path="(thời gian)",kind="burst",examples=bursts,basis="≥6 lần gọi trong 1 giây"} end
                if #dists>0 or #anom>0 then out[rm]={remote=rm,calls=#l,distributions=cap(dists,12),anomalies=cap(anom,10)} end
            end
        end
        return {remotes=out}
    end
    -- chuan hoa nguon goi
    function IN.callerNorm(calls)
        local list=sortedCalls(calls)
        local by,order=groupByRemote(list)
        local out={}
        for _,rm in ipairs(order) do
            local l=by[rm]
            local cnt,n={}, 0
            for _,c in ipairs(l) do
                local cr=c.caller
                if type(cr)=="table" then
                    local sc=tostring(cr.script or cr.source or "?")
                    local key=lastSeg(sc).."|"..tostring(cr.func or "?")
                    local g=cnt[key]
                    if not g then g={script=sc,func=cr.func,line=cr.line,n=0};cnt[key]=g end
                    g.n=g.n+1;n=n+1
                end
            end
            if n>0 then
                local rows={}
                for k,g in pairs(cnt) do rows[#rows+1]={script=g.script,func=g.func,line=g.line,calls=g.n,share=r2(g.n/n)} end
                table.sort(rows,function(a,b) if a.calls~=b.calls then return a.calls>b.calls end return tostring(a.script)<tostring(b.script) end)
                out[rm]={callers=cap(rows,4),withCaller=n,of=#l,multipleCallers=(#rows>1) or nil}
            end
        end
        return out
    end
    -- vai tro remote (gia thuyet)
    function IN.remoteRoles(entry,roles,pairs_,deps)
        local f=entry
        local basis,scores={}, {}
        local function add(role,pts,why) scores[role]=(scores[role] or 0)+pts;basis[role]=basis[role] or {};basis[role][#basis[role]+1]=why end
        local cyc=f.cycle or {}
        local trig=0
        for _,t in ipairs(f.triggers or {}) do trig=trig+(t.count or 0) end
        local triggered=(f.measured or 0)>0 and trig>=0.5*math.max(1,f.calls or 1)
        local changes=(f.successRate or 0)>=0.3
        local dyn=roles and roles.dynamicPaths and #roles.dynamicPaths>0
        local hasResp=pairs_ and (pairs_.invoke or #(pairs_.responses or {})>0)
        local nm=lastSeg(tostring(f.remote)):lower()
        if cyc.kind=="periodic" and not changes and not triggered then add("anti_cheat_or_heartbeat",2,"chu kỳ đều, không đổi state, không do hành động người chơi") if dyn then add("anti_cheat_or_heartbeat",2,"tham số có dấu thời gian/đếm/chữ ký") end end
        if cyc.kind=="periodic" and changes and not triggered then add("background_sync",2,"chu kỳ đều và có đổi state, không có hành động kích hoạt") end
        if not changes and (f.measured or 0)>=3 and not hasResp then add("telemetry",1,"không đổi state, không có phản hồi") end
        if nm:find("analytic") or nm:find("telemetry") or nm:find("log") or nm:find("metric") then add("telemetry",1,"tên remote gợi ý (chỉ là gợi ý)") end
        if triggered then add("ui_or_player_trigger",2,"phần lớn lần gọi có hành động kích hoạt ngay trước") end
        if changes and cyc.kind~="periodic" then add("player_action",2,"đổi state, không theo chu kỳ đều") end
        if hasResp then add("request_response",1,"có phản hồi/giá trị trả về ghép được") end
        if cyc.kind=="burst_or_spam" then add("burst_sender",1,"khoảng cách giữa các lần gọi rất ngắn") end
        local best,bs
        for role,s in pairs(scores) do if not bs or s>bs or (s==bs and role<best) then best=role;bs=s end end
        if not best then return {role="unknown",confidence="LOW",basis={"chưa đủ dữ liệu"}} end
        return {role=best,score=bs,confidence=bs>=4 and "MEDIUM" or "LOW",basis=basis[best],alternatives=(function() local a={} for r,s in pairs(scores) do if r~=best then a[#a+1]=r end end table.sort(a) return a end)(),
            note="Vai trò là giả thuyết từ chu kỳ, kết quả đo và tham số; không phải xác nhận từ phía server."}
    end
    -- B10: baseline nhieu phien theo remote (luu vao ledger)
    function IN.remoteBaseline(ledger,sid,ver,report)
        local res={status="NO_LEDGER",remotes={}}
        if type(ledger)~="table" then return res end
        local base=ledger.remoteBase
        if type(base)~="table" then base={};ledger.remoteBase=base end
        local names={}
        for _,f in ipairs(report and report.functions or {}) do names[#names+1]=f end
        table.sort(names,function(a,b) if a.calls~=b.calls then return a.calls>b.calls end return a.remote<b.remote end)
        local nSess=0
        local devs={}
        for i,f in ipairs(names) do
            if i>150 then break end
            local e=base[f.remote]
            if type(e)~="table" or type(e.hist)~="table" then e={hist={}};base[f.remote]=e end
            local prior={}
            for _,h in ipairs(e.hist) do if h.sid~=sid then prior[#prior+1]=h end end
            local d={}
            if #prior>=3 then
                local cs,ss={}, {}
                for _,h in ipairs(prior) do cs[#cs+1]=h.calls;if h.successRate then ss[#ss+1]=h.successRate end end
                local mc=median(cs)
                local dev={}
                for _,v in ipairs(cs) do dev[#dev+1]=math.abs(v-mc) end
                local mad=median(dev) or 0
                if mc and math.abs(f.calls-mc)>math.max(3*mad,0.3*mc,2) then d[#d+1]=("số lần gọi %d (thường %s, MAD %s)"):format(f.calls,tostring(mc),tostring(mad)) end
                local ms=median(ss)
                if ms and f.successRate and math.abs(f.successRate-ms)>=0.3 then d[#d+1]=("tỉ lệ đổi state %d%% (thường %d%%)"):format(math.floor(f.successRate*100+0.5),math.floor(ms*100+0.5)) end
                res.remotes[f.remote]={status="COMPARED",priorSessions=#prior,deviations=d}
                if #d>0 then devs[#devs+1]=f.remote end
            else
                res.remotes[f.remote]={status="BASELINE_BUILDING",priorSessions=#prior}
            end
            local kept={}
            for _,h in ipairs(e.hist) do if h.sid~=sid then kept[#kept+1]=h end end
            kept[#kept+1]={sid=sid,ver=ver,calls=f.calls,successRate=f.successRate,period=f.cycle and f.cycle.period}
            while #kept>12 do table.remove(kept,1) end
            e.hist=kept
            nSess=math.max(nSess,#kept)
        end
        -- gioi han so remote luu
        local keys={}
        for k in pairs(base) do keys[#keys+1]=k end
        if #keys>300 then table.sort(keys);for i=301,#keys do base[keys[i]]=nil end end
        res.status="OK";res.maxSessionsInBaseline=nSess;res.remotesWithDeviation=devs
        res.note="Đường cơ sở dùng trung vị của tối đa 11 phiên trước (cần ≥3). Độ lệch có thể do cách chơi khác nhau, không nhất thiết do game thay đổi."
        return res
    end
    -- P2.8: muc do nghiem trong cua thay doi schema
    function IN.schemaSeverity(se)
        local rows={}
        local function sev(ch)
            if ch.change=="removed" or ch.change=="type_changed" or ch.change=="argc_changed" then return "HIGH" end
            if ch.change=="presence_changed" then return "MEDIUM" end
            if ch.change=="added" then return (tostring(ch.after):find("|opt",1,true)) and "LOW" or "MEDIUM" end
            return "LOW"
        end
        local function take(src,where)
            for _,ch in ipairs(src or {}) do
                rows[#rows+1]={remote=ch.remote,path=ch.path,change=ch.change,before=ch.before,after=ch.after,severity=sev(ch),scope=where}
            end
        end
        take(se and se.changes,"vs_previous_session")
        take(se and se.withinSession and se.withinSession.changes,"within_session")
        local order={HIGH=1,MEDIUM=2,LOW=3}
        table.sort(rows,function(a,b) if order[a.severity]~=order[b.severity] then return order[a.severity]<order[b.severity] end return (a.remote..a.path)<(b.remote..b.path) end)
        local by={}
        for _,r in ipairs(rows) do by[r.remote]=by[r.remote] or {};local t=by[r.remote];if #t<8 then t[#t+1]=r end end
        local cnt={HIGH=0,MEDIUM=0,LOW=0}
        for _,r in ipairs(rows) do cnt[r.severity]=cnt[r.severity]+1 end
        return {counts=cnt,byRemote=by,total=#rows,note="HIGH = mất tham số / đổi kiểu / đổi số tham số; MEDIUM = tham số bắt buộc mới hoặc đổi tính tùy chọn; LOW = tham số tùy chọn mới."}
    end
    -- P0.3 (ke hoach, khong gui gi): bien the tham so trong MIEN DA QUAN SAT
    function IN.fuzzPlan(rolesEntry,rateRow,opts)
        opts=opts or {}
        local maxV=opts.maxVariants or 12
        local plan,skipped={}, {}
        if not rolesEntry then return {variants=plan,skipped={{reason="no_roles"}}} end
        if #(rolesEntry.dynamicPaths or {})>0 then skipped[#skipped+1]={reason="dynamic_params",paths=rolesEntry.dynamicPaths} end
        for _,p in ipairs(rolesEntry.params or {}) do
            if not p.dynamic and not p.sensitive and (p.role=="enum" or p.role=="flag" or p.role=="id_or_quantity" or p.role=="range_numeric") and #plan<maxV then
                if p.role=="range_numeric" or p.role=="id_or_quantity" then
                    if p.min~=nil then plan[#plan+1]={path=p.path,to=p.min,basis="giá trị nhỏ nhất đã quan sát"} end
                    if p.max~=nil and p.max~=p.min and #plan<maxV then plan[#plan+1]={path=p.path,to=p.max,basis="giá trị lớn nhất đã quan sát"} end
                else
                    for _,ex in ipairs(p.valuesObserved or {}) do if #plan<maxV then plan[#plan+1]={path=p.path,to=ex,basis="giá trị đã quan sát"} end end
                end
            end
        end
        local gap=1.5
        if rateRow and rateRow.minSuccessInterval then gap=math.max(gap,rateRow.minSuccessInterval*1.2) end
        return {variants=plan,spacingSeconds=r2(gap),skipped=skipped,
            note="Chỉ dùng giá trị đã từng thấy trong phiên (không ngoài miền quan sát). Không gửi gì cho tới khi có tệp allow do bạn tạo."}
    end
    -- A4: do lech dong ho client<->server tu cac su kien co serverTime
    function IN.clockSync(events)
        local offs={}
        for _,e in ipairs(events or {}) do
            local c,s=tonumber(e.clock),tonumber(e.serverTime)
            if c and s then offs[#offs+1]={c,s-c} end
        end
        if #offs<3 then return {status="TOO_FEW",samples=#offs} end
        local vals={}
        for _,o in ipairs(offs) do vals[#vals+1]=o[2] end
        local med=median(vals)
        local dev={}
        for _,v in ipairs(vals) do dev[#dev+1]=math.abs(v-med) end
        -- do troi: hoi quy tuyen tinh offset theo thoi gian
        local n,sx,sy,sxx,sxy=#offs,0,0,0,0
        local x0=offs[1][1]
        for _,o in ipairs(offs) do local x=o[1]-x0;sx=sx+x;sy=sy+o[2];sxx=sxx+x*x;sxy=sxy+x*o[2] end
        local den=n*sxx-sx*sx
        local slope=den~=0 and (n*sxy-sx*sy)/den or 0
        return {status="OK",samples=n,medianOffset=rnd3(med),jitterMAD=rnd3(median(dev)),driftSecondsPerSecond=slope,driftPpm=math.floor(slope*1e6+0.5),
            note="offset = serverTime − os.clock phía client; dùng để quy các sự kiện về một trục. Không phải độ trễ mạng."}
    end
    -- P2.10: ho so mot remote (tong hop tat ca)
    function IN.remoteDossier(inp)
        inp=inp or {}
        local beh=inp.behavior or {}
        local roles=(inp.roles or {}).remotes or {}
        local resp=(inp.responses or {}).remotes or {}
        local deps=inp.deps or {}
        local rl={}
        for _,r in ipairs((inp.rates or {}).remotes or {}) do rl[r.remote]=r end
        local ao=(inp.argOutcome or {}).remotes or {}
        local dist=(inp.dist or {}).remotes or {}
        local callers=inp.callers or {}
        local base=(inp.baseline or {}).remotes or {}
        local sev=(inp.severity or {}).byRemote or {}
        local depIn,depOut={}, {}
        for _,e in ipairs(deps.edges or {}) do
            depOut[e.from]=depOut[e.from] or {};depIn[e.to]=depIn[e.to] or {}
            if #depOut[e.from]<5 then depOut[e.from][#depOut[e.from]+1]=e end
            if #depIn[e.to]<5 then depIn[e.to][#depIn[e.to]+1]=e end
        end
        local conds,excl={}, {}
        for _,c in ipairs(deps.stateConditions or {}) do conds[c.remote]=conds[c.remote] or {};local t=conds[c.remote];if #t<5 then t[#t+1]=c end end
        for _,x in ipairs(deps.exclusion or {}) do
            excl[x.a]=excl[x.a] or {};excl[x.a][#excl[x.a]+1]=x.b
            excl[x.b]=excl[x.b] or {};excl[x.b][#excl[x.b]+1]=x.a
        end
        local cards,omitted={}, 0
        for i,f in ipairs(beh.functions or {}) do
            if i>(inp.maxRemotes or 400) then omitted=omitted+1
            else
                local rm=f.remote
                local re=roles[rm]
                local pe=resp[rm]
                local role=IN.remoteRoles(f,re,pe,deps)
                local card={remote=rm,role=role,calls=f.calls,measured=f.measured,notMeasured=f.notMeasured,
                    functionGuess=f.functionGuess,cycle=f.cycle,outcomes=f.outcomes,successRate=f.successRate,
                    parameters=re and {params=re.params,dynamicPaths=re.dynamicPaths,replayableExact=re.replayableExact,note=re.note} or nil,
                    requestResponse=pe,dependsOn=depIn[rm],unlocks=depOut[rm],stateConditions=conds[rm],neverAdjacentTo=excl[rm] and cap(excl[rm],5) or nil,
                    rateLimit=rl[rm],valueToOutcome=ao[rm] and ao[rm].findings or nil,distribution=dist[rm],callers=callers[rm],baseline=base[rm],
                    schemaChanges=sev[rm],stateKeysChanged=f.stateKeysChanged,triggers=f.triggers,remoteToState=f.remoteToState,
                    evidence=f.evidence,confidence=f.confidence}
                if inp.fuzz then card.fuzzPlan=IN.fuzzPlan(re,rl[rm],{maxVariants=12}) end
                cards[#cards+1]=card
            end
        end
        return {schema="RUM_V11_REMOTE_DOSSIER_V1",session=inp.session,remotes=#cards,omittedRemotes=omitted,cards=cards,
            note="Mỗi thẻ gộp mọi quan sát về một remote. Vai trò, phụ thuộc, cooldown, giá trị→kết quả đều là GIẢ THUYẾT quan sát phía client (không thấy server)."}
    end
    -- ---------- 19) BAN DO Y NGHIA GAMEPLAY, VONG DOI HANH DONG, DO TIN CAY, NOI DUNG MOI, CHONG NHIEU, CHONG MAU THUAN, TOAN VEN DU LIEU, HEATMAP ----------
    local function ck2(c) return tonumber(c.clock) or tonumber(c.t) or 0 end
    -- Tat ca deu la NANG CAP tren du lieu da thu thap (khong them hook moi, khong doc them gi tu game).
    -- ===== 1) Gameplay Semantic Map: phan loai remote theo Y NGHIA gameplay (combat/economy/...), KHONG chi dua vao "vai tro hanh vi" (anti_cheat/telemetry/...) da co o remoteRoles =====
    local SEM_RULES={
        {cat="combat",words={"damage","attack","hit","kill","die","death","health","heal","respawn","weapon","fire","shoot","melee"}},
        {cat="economy",words={"buy","sell","shop","purchase","coin","gem","gold","cash","price","cost","currency","wallet","gacha","spin","reward"}},
        {cat="inventory",words={"equip","unequip","item","inventory","slot","drop","pickup","craft","inv"}},
        {cat="progression",words={"xp","exp","level","levelup","rank","prestige","unlock","skill","upgrade","tier"}},
        {cat="social",words={"chat","friend","party","team","guild","trade","invite","emote","report"}},
        {cat="quest",words={"quest","mission","task","objective","complete","claim","daily","achievement"}},
        {cat="movement",words={"teleport","spawn","move","jump","dash","fly","position","tp"}},
        {cat="ui_navigation",words={"menu","open","close","toggle","tab","panel","page","settings"}},
        {cat="anti_cheat_or_system",words={"heartbeat","ping","sync","anticheat","verify","check","validate","telemetry","analytics"}},
    }
    local function semTokenize(name)
        local out={}
        for w in tostring(name or ""):gmatch("%a+") do out[#out+1]=w:lower() end
        return out
    end
    local function semStateKeys(calls,remote)
        local keys={}
        for _,c in ipairs(calls or {}) do
            if tostring(c.remote)==remote and type(c.stateDiff)=="table" then
                for k in pairs(c.stateDiff) do keys[tostring(k):lower()]=true end
            end
        end
        return keys
    end
    function IN.semanticMap(calls,opts)
        opts=opts or {}
        local present={}
        for _,c in ipairs(calls or {}) do
            if type(c)=="table" and c.remote~=nil then present[tostring(c.remote)]=true end
        end
        local out={}
        local names={}
        for rm in pairs(present) do names[#names+1]=rm end
        table.sort(names)
        for _,rm in ipairs(names) do
            local toks=semTokenize(lastSeg(rm))
            local keys=semStateKeys(calls,rm)
            local scores,basis={}, {}
            local function add(cat,pts,why) scores[cat]=(scores[cat] or 0)+pts;basis[cat]=basis[cat] or {};basis[cat][#basis[cat]+1]=why end
            for _,rule in ipairs(SEM_RULES) do
                for _,w in ipairs(rule.words) do
                    for _,t in ipairs(toks) do
                        if t:find(w,1,true) then add(rule.cat,2,"tên remote chứa '"..w.."'");break end
                    end
                    for k in pairs(keys) do
                        if k:find(w,1,true) then add(rule.cat,1,"khóa state '"..k.."' liên quan '"..w.."'");break end
                    end
                end
            end
            local best,bs
            for cat,s in pairs(scores) do if not bs or s>bs or (s==bs and cat<best) then best,bs=cat,s end end
            if not best then
                out[rm]={category="unknown",confidence="LOW",basis={"không đủ tín hiệu tên/khóa state để phân loại"}}
            else
                local alt={}
                for cat in pairs(scores) do if cat~=best then alt[#alt+1]=cat end end
                table.sort(alt)
                out[rm]={category=best,score=bs,confidence=(bs>=4) and "MEDIUM" or "LOW",basis=cap(basis[best],4),alternatives=alt}
            end
        end
        return {schema="RUM_V11_SEMANTIC_MAP_V1",remotes=out,
            note="Phân loại dựa trên từ khóa trong tên Remote và tên khóa state đổi theo sau; là GIẢ THUYẾT ngôn ngữ học (khớp chuỗi), không đọc được mã nguồn server. Remote đặt tên viết tắt/không phải tiếng Anh/mã hóa thường rơi vào 'unknown'."}
    end
    -- ===== 2) Action Lifecycle: vong doi 1 hanh dong cuc bo (started -> executing -> completed/failed/no_network_effect) =====
    function IN.actionLifecycle(actionLog,calls,opts)
        opts=opts or {}
        local win=opts.window or 3
        if type(actionLog)~="table" or type(actionLog.actions)~="table" then
            return {status="NO_ACTION_LOG",note="Cần Action Recorder (actionLog) để dựng vòng đời; bật SCAN/REC trước."}
        end
        local list={}
        for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil then list[#list+1]=c end end
        table.sort(list,function(a,b) return ck2(a)<ck2(b) end)
        local lifecycles={}
        local counts={started=0,executing=0,completed=0,completed_unknown_effect=0,failed=0,no_network_effect=0}
        for _,a in ipairs(actionLog.actions) do
            local entry={action=a.kind,path=a.path,startedAt=a.clock,state="started"}
            counts.started=counts.started+1
            local c
            for _,cc in ipairs(list) do
                local t=ck2(cc)
                if t>=a.clock and t-a.clock<=win then c=cc;break end
            end
            if c then
                entry.remote=tostring(c.remote)
                entry.calledAtDelaySeconds=r2(ck2(c)-a.clock)
                if c.observed then
                    if c.outcome=="state_changed" then
                        entry.state="completed";counts.completed=counts.completed+1
                    elseif c.outcome=="failure_message" or (type(c.notices)=="table" and #c.notices>0) then
                        entry.state="failed";counts.failed=counts.failed+1
                        if type(c.notices)=="table" and c.notices[1] then entry.failureReason=tostring(c.notices[1].text):sub(1,160) end
                    else
                        entry.state="completed_unknown_effect";counts.completed_unknown_effect=counts.completed_unknown_effect+1
                    end
                else
                    entry.state="executing";counts.executing=counts.executing+1
                end
            else
                entry.state="no_network_effect";counts.no_network_effect=counts.no_network_effect+1
            end
            lifecycles[#lifecycles+1]=entry
        end
        local trunc=0
        if #lifecycles>2000 then
            trunc=#lifecycles-2000
            local keep={}
            for i=#lifecycles-1999,#lifecycles do keep[#keep+1]=lifecycles[i] end
            lifecycles=keep
        end
        return {schema="RUM_V11_ACTION_LIFECYCLE_V1",total=#lifecycles+trunc,truncatedOldest=trunc,counts=counts,lifecycles=lifecycles,windowSeconds=win,
            note="'completed'/'failed' suy ra từ outcome quan sát được (state_changed / failure_message / notices lỗi) của lần gọi Remote gần nhất sau hành động trong cửa sổ; không phải xác nhận logic server."}
    end
    -- ===== 3) Confidence Engine: diem tin cay THONG NHAT cho tung remote, dua tren so mau da do + nhat quan qua baseline nhieu phien + co ghep duoc phan hoi =====
    function IN.confidenceScore(ev)
        ev=ev or {}
        local n=tonumber(ev.samples) or 0
        local consistent=ev.consistentAcrossSessions
        local score=0
        if n>=30 then score=score+40 elseif n>=10 then score=score+25 elseif n>=3 then score=score+10 end
        if consistent==true then score=score+30 elseif consistent==false then score=score-20 end
        if ev.hasServerResponse then score=score+20 end
        if ev.corroborated then score=score+10 end
        score=math.max(0,math.min(100,score))
        local tier
        if n==0 then tier="UNVERIFIED"
        elseif score>=70 then tier="VERIFIED"
        elseif score>=35 then tier="HYPOTHESIS"
        else tier="WEAK_HYPOTHESIS" end
        return {score=score,tier=tier,samples=n}
    end
    function IN.confidenceEngine(dossier)
        local rows={}
        for _,card in ipairs((dossier or {}).cards or {}) do
            local consistent
            local base=card.baseline
            if type(base)=="table" and base.status=="COMPARED" then consistent=(#(base.deviations or {})==0) end
            local c=IN.confidenceScore({samples=card.measured or card.calls or 0,consistentAcrossSessions=consistent,hasServerResponse=card.requestResponse~=nil})
            rows[#rows+1]={remote=card.remote,confidence=c}
        end
        table.sort(rows,function(a,b) return a.remote<b.remote end)
        return {schema="RUM_V11_CONFIDENCE_ENGINE_V1",remotes=cap(rows,300),
            note="Công thức tin cậy nội bộ (số lần đo được + nhất quán qua baseline nhiều phiên + có ghép được phản hồi); là heuristic xếp hạng, KHÔNG phải xác suất thống kê chính thức. Áp lên dữ liệu đã có trong Remote_Dossier, không tự thu thập thêm."}
    end
    -- ===== 4) Dynamic Content: noi dung (remote/UI) lan dau xuat hien SAU mot khoang grace ke tu dau phien ghi =====
    function IN.dynamicContent(calls,uiLife,opts)
        opts=opts or {}
        local grace=opts.grace or 5
        local list={}
        for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil then list[#list+1]=c end end
        table.sort(list,function(a,b) return ck2(a)<ck2(b) end)
        local firstSeen,newRemotes={}, {}
        local t0
        for _,c in ipairs(list) do
            local t=ck2(c)
            t0=t0 or t
            local rm=tostring(c.remote)
            if not firstSeen[rm] then
                firstSeen[rm]=t
                if t-t0>grace then newRemotes[#newRemotes+1]={remote=rm,firstSeenAtSeconds=r2(t-t0)} end
            end
        end
        table.sort(newRemotes,function(a,b) return a.firstSeenAtSeconds<b.firstSeenAtSeconds end)
        local newUi={}
        if type(uiLife)=="table" and type(uiLife.intervals)=="table" then
            local minShown
            for _,iv in ipairs(uiLife.intervals) do if not minShown or iv.shownAt<minShown then minShown=iv.shownAt end end
            if minShown then
                for _,iv in ipairs(uiLife.intervals) do
                    if iv.shownAt-minShown>grace then newUi[#newUi+1]={path=iv.path,className=iv.className,appearedAtSeconds=r2(iv.shownAt-minShown)} end
                end
            end
        end
        return {schema="RUM_V11_DYNAMIC_CONTENT_V1",graceSeconds=grace,newRemotesCalledMidSession=cap(newRemotes,200),newUiShownMidSession=cap(newUi,200),
            note="'Mới' = lần đầu quan sát được sau 'graceSeconds' kể từ đầu phiên ghi; có thể do game tải nội dung theo tầng (lazy load) chứ chưa chắc là nội dung thật sự mới, chưa từng có."}
    end
    -- ===== 5) Contradiction Detector: cung remote + cung chuoi tham so nhung ket qua khac nhau dang ke =====
    function IN.contradictionReport(calls)
        local byKey={}
        for _,c in ipairs(calls or {}) do
            if type(c)=="table" and c.remote~=nil and c.observed then
                local sig=tostring(c.remote).."|"..tostring(c.argsText or "")
                local e=byKey[sig]
                if not e then e={remote=tostring(c.remote),argsText=c.argsText,outcomes={}};byKey[sig]=e end
                local o=tostring(c.outcome or "?")
                e.outcomes[o]=(e.outcomes[o] or 0)+1
            end
        end
        local rows={}
        for _,e in pairs(byKey) do
            local total,distinct,top,topN=0,0,nil,nil
            for o,n in pairs(e.outcomes) do
                total=total+n;distinct=distinct+1
                if not topN or n>topN then top,topN=o,n end
            end
            if distinct>=2 and total>=4 then
                local minority=total-topN
                if minority/total>=0.2 then
                    rows[#rows+1]={remote=e.remote,argsText=e.argsText,totalCalls=total,outcomes=e.outcomes,dominant=top,minorityRatio=r2(minority/total)}
                end
            end
        end
        table.sort(rows,function(a,b) return a.minorityRatio>b.minorityRatio end)
        return {schema="RUM_V11_CONTRADICTION_REPORT_V1",total=#rows,contradictions=cap(rows,200),
            note="Cùng remote + cùng chuỗi tham số (đã rút gọn thành văn bản) nhưng kết quả quan sát khác nhau ở mức ≥20% số lần; có thể do yếu tố phía server không thấy được (cooldown, state khác, RNG), chưa chắc là lỗi logic của game."}
    end
    -- ===== 6) Data Integrity: gop lossLedger + completeness (da co san o Full report) thanh 1 ket luan ro rang that/thieu =====
    function IN.dataIntegrityReport(lossRows,completeness)
        local totalLoss,affectsRaw=0,0
        for _,l in ipairs(lossRows or {}) do
            totalLoss=totalLoss+(l.count or 0)
            if l.affectsRaw and (l.count or 0)>0 then affectsRaw=affectsRaw+(l.count or 0) end
        end
        local intact=completeness and completeness.intact or false
        local verdict
        if affectsRaw==0 and intact then verdict="REAL_DATA_INTACT"
        elseif affectsRaw==0 then verdict="SUMMARY_ONLY_INCOMPLETE"
        elseif affectsRaw<20 then verdict="MINOR_RAW_LOSS"
        else verdict="SIGNIFICANT_RAW_LOSS" end
        return {schema="RUM_V11_DATA_INTEGRITY_V1",verdict=verdict,totalLossEvents=totalLoss,rawAffectingLossEvents=affectsRaw,completenessIntact=intact,byReason=lossRows,
            note="verdict rút từ lossLedger + completeness đã tính sẵn cho lần xuất này; SIGNIFICANT_RAW_LOSS nghĩa là Remote_Raw có thể thiếu/cắt — các suy luận dựa trên nó (Semantic Map, Lifecycle, Confidence...) nên xem lại."}
    end
    -- ===== 7) Coverage Heatmap: nhom remote theo vung Y NGHIA (Semantic Map) x trang thai da/chua quan sat =====
    function IN.coverageHeatmap(known,uncalled,semanticMap)
        local zones={}
        local uncSet={}
        for _,id in ipairs(uncalled or {}) do uncSet[id]=true end
        local function zoneFor(rm)
            local e=semanticMap and semanticMap.remotes and semanticMap.remotes[rm]
            return e and e.category or "unknown"
        end
        for _,k in ipairs(known or {}) do
            local rm=k.id
            local z=zoneFor(rm)
            zones[z]=zones[z] or {zone=z,total=0,observed=0,neverCalled=0}
            zones[z].total=zones[z].total+1
            if uncSet[rm] then zones[z].neverCalled=zones[z].neverCalled+1 else zones[z].observed=zones[z].observed+1 end
        end
        local rows={}
        for _,v in pairs(zones) do
            v.coveragePct=v.total>0 and r2(v.observed/v.total*100) or 0
            rows[#rows+1]=v
        end
        table.sort(rows,function(a,b) return a.coveragePct<b.coveragePct end)
        return {schema="RUM_V11_COVERAGE_HEATMAP_V1",zones=rows,
            note="Phân vùng dựa trên Gameplay Semantic Map (giả thuyết, có thể 'unknown' chiếm nhiều); % quan sát chỉ tính đã gọi hay chưa, không đo độ sâu phân tích từng remote."}
    end
end


RUM.Tests.add("semantic map: phan loai theo tu khoa ten remote + khoa state, 'unknown' khi khong du tin hieu",function()
    local calls={}
    for i=1,5 do calls[#calls+1]={remote="G.BuyItem",clock=i,observed=true,stateDiff={Coins={before=10,after=5}}} end
    for i=1,5 do calls[#calls+1]={remote="G.Attack",clock=i+10,observed=true,stateDiff={Health={before=100,after=80}}} end
    calls[#calls+1]={remote="G.xkq19",clock=99,observed=true}
    local m=RUM.Intel.semanticMap(calls)
    local a=m.remotes["G.BuyItem"]
    local b=m.remotes["G.Attack"]
    local c=m.remotes["G.xkq19"]
    return a.category=="economy" and b.category=="combat" and c.category=="unknown",("a=%s b=%s c=%s"):format(tostring(a.category),tostring(b.category),tostring(c.category))
end)
RUM.Tests.add("action lifecycle: started->executing/completed/failed/no_network_effect dung theo outcome quan sat duoc",function()
    local actionLog={actions={
        {clock=1,kind="buttonActivated",path="G.Buy"},
        {clock=10,kind="buttonActivated",path="G.Fail"},
        {clock=20,kind="buttonActivated",path="G.Alone"},
    }}
    local calls={
        {remote="G.Buy",clock=1.2,observed=true,outcome="state_changed"},
        {remote="G.Fail",clock=10.1,observed=true,outcome="failure_message",notices={{kind="failure",text="khong du tien"}}},
    }
    local r=RUM.Intel.actionLifecycle(actionLog,calls)
    local l1,l2,l3=r.lifecycles[1],r.lifecycles[2],r.lifecycles[3]
    return l1.state=="completed" and l2.state=="failed" and l2.failureReason:find("khong du tien",1,true)~=nil and l3.state=="no_network_effect"
        and r.counts.completed==1 and r.counts.failed==1 and r.counts.no_network_effect==1,
        ("%s %s %s"):format(tostring(l1.state),tostring(l2.state),tostring(l3.state))
end)
RUM.Tests.add("action lifecycle: khong co actionLog thi tra NO_ACTION_LOG, khong gia bo co du lieu",function()
    local r=RUM.Intel.actionLifecycle(nil,{})
    return r.status=="NO_ACTION_LOG","status "..tostring(r.status)
end)
RUM.Tests.add("confidence engine: nhieu mau + nhat quan baseline + co phan hoi => VERIFIED; it mau => UNVERIFIED/WEAK",function()
    local dossier={cards={
        {remote="G.A",measured=40,requestResponse={x=1},baseline={status="COMPARED",deviations={}}},
        {remote="G.B",measured=0},
    }}
    local r=RUM.Intel.confidenceEngine(dossier)
    local a,b
    for _,x in ipairs(r.remotes) do if x.remote=="G.A" then a=x elseif x.remote=="G.B" then b=x end end
    return a.confidence.tier=="VERIFIED" and b.confidence.tier=="UNVERIFIED",("a=%s b=%s"):format(a.confidence.tier,b.confidence.tier)
end)
RUM.Tests.add("dynamic content: remote/UI xuat hien sau grace tinh la 'moi', dau phien thi khong",function()
    local calls={{remote="G.Early",clock=0,observed=true},{remote="G.Late",clock=50,observed=true}}
    local uiLife={intervals={{path="G.MenuA",shownAt=0,className="Frame"},{path="G.MenuB",shownAt=60,className="Frame"}}}
    local r=RUM.Intel.dynamicContent(calls,uiLife,{grace=5})
    local foundLate,foundEarly=false,false
    for _,x in ipairs(r.newRemotesCalledMidSession) do if x.remote=="G.Late" then foundLate=true end if x.remote=="G.Early" then foundEarly=true end end
    local foundUiB=false
    for _,x in ipairs(r.newUiShownMidSession) do if x.path=="G.MenuB" then foundUiB=true end end
    return foundLate and not foundEarly and foundUiB,("late=%s early=%s uiB=%s"):format(tostring(foundLate),tostring(foundEarly),tostring(foundUiB))
end)
RUM.Tests.add("contradiction detector: cung remote+tham so nhung ket qua khac nhau >=20% thi bao, duoi nguong thi khong",function()
    local calls={}
    for i=1,10 do calls[#calls+1]={remote="G.X",observed=true,argsText="a=1",outcome=(i<=7) and "state_changed" or "failure_message"} end
    local r=RUM.Intel.contradictionReport(calls)
    if #r.contradictions~=1 then return false,"so luong "..#r.contradictions end
    local calls2={}
    for i=1,10 do calls2[#calls2+1]={remote="G.Y",observed=true,argsText="a=1",outcome=(i<=9) and "state_changed" or "failure_message"} end
    local r2=RUM.Intel.contradictionReport(calls2)
    return r.contradictions[1].remote=="G.X" and #r2.contradictions==0,"r2 "..#r2.contradictions
end)
RUM.Tests.add("data integrity: khong mat du lieu tho + completeness nguyen ven => REAL_DATA_INTACT; mat nhieu => SIGNIFICANT_RAW_LOSS",function()
    local lossOk={{id="a",count=0,affectsRaw=true}}
    local r1=RUM.Intel.dataIntegrityReport(lossOk,{intact=true})
    local lossBad={{id="a",count=50,affectsRaw=true}}
    local r2=RUM.Intel.dataIntegrityReport(lossBad,{intact=false})
    return r1.verdict=="REAL_DATA_INTACT" and r2.verdict=="SIGNIFICANT_RAW_LOSS",("%s %s"):format(r1.verdict,r2.verdict)
end)
RUM.Tests.add("coverage heatmap: gop theo vung semantic map, tinh dung % da quan sat / chua goi",function()
    local known={{id="G.Buy"},{id="G.Sell"},{id="G.Attack"}}
    local unc={"G.Sell"}
    local sem={remotes={["G.Buy"]={category="economy"},["G.Sell"]={category="economy"},["G.Attack"]={category="combat"}}}
    local r=RUM.Intel.coverageHeatmap(known,unc,sem)
    local econ,combat
    for _,z in ipairs(r.zones) do if z.zone=="economy" then econ=z elseif z.zone=="combat" then combat=z end end
    return econ.total==2 and econ.observed==1 and econ.neverCalled==1 and econ.coveragePct==50 and combat.coveragePct==100,
        ("econ=%s combat=%s"):format(tostring(econ and econ.coveragePct),tostring(combat and combat.coveragePct))
end)
RUM.Tests.add("remote sau: vai tro tham so - hang, enum, dem tang, dau thoi gian, chu ky, khoa; tham so dong -> khong replay nguyen xi",function()
    local calls={}
    for i=1,10 do
        calls[#calls+1]={remote="G.Act",clock=i,callIndex=i,args={argc=4,values={["1"]="Buy",["2"]=(i%2==0) and "Sword" or "Shield",["3"]=i,["4"]=1700000000+i*3}}}
        calls[#calls+1]={remote="G.Sig",clock=i+0.5,callIndex=100+i,args={argc=1,values={["1"]=("abcdef0123456789"):rep(2):sub(1,31)..tostring(i%10)..string.char(97+i)}}}
    end
    local r=IN.argRoles(calls)
    local role={}
    for _,p in ipairs(r.remotes["G.Act"].params) do role[p.path]=p.role end
    if role.a1~="constant" or role.a2~="enum" or role.a3~="counter" or role.a4~="timestamp_like" then return false,"roles "..IN.dbgStr(role) end
    if r.remotes["G.Act"].replayableExact~=false or #r.remotes["G.Act"].dynamicPaths~=2 then return false,"dynamic" end
    local sig=r.remotes["G.Sig"].params[1]
    return sig.role=="token_or_signature" and sig.dynamic==true,"sig "..tostring(sig.role)
end)
RUM.Tests.add("remote sau: tham so ten nhay cam (password/token...) khong lo gia tri mau/phan bo/ke hoach fuzz",function()
    local calls={}
    for i=1,10 do calls[#calls+1]={remote="G.Login",clock=i,callIndex=i,observed=true,outcome=(i%2==0) and "state_changed" or "failure_message",args={argc=1,values={["1"]={_t="table",fields={password="hunter"..(i%3),user="u"}}}}} end
    local r=IN.argRoles(calls)
    local pw
    for _,p in ipairs(r.remotes["G.Login"].params) do if p.path=="a1.password" then pw=p end end
    if not pw or not pw.sensitive or pw.examples[1]~="[ẩn]" or #pw.valuesObserved~=0 then return false,"roles" end
    local txt=IN.dbgStr(IN.argOutcome(calls))..IN.dbgStr(IN.argDist(calls))..IN.dbgStr(IN.fuzzPlan(r.remotes["G.Login"],nil,{}))
    return not txt:find("hunter",1,true),"lo gia tri"
end)
RUM.Tests.add("remote sau: ghep request->response theo thoi gian + gia tri tra ve InvokeServer",function()
    local calls,inc={}, {}
    for i=1,8 do
        calls[#calls+1]={remote="G.Req",clock=i*2,callIndex=i,args={argc=0,values={}}}
        inc[#inc+1]={remote="G.Resp",clock=i*2+0.2}
        calls[#calls+1]={remote="G.Fn",clock=i*2+0.5,callIndex=100+i,method="InvokeServer",className="RemoteFunction",retText="ok",invokeSeconds=0.1*i}
    end
    for i=1,5 do inc[#inc+1]={remote="G.Noise",clock=100+i*7} end
    local r=IN.pairResponses(calls,inc,{window=1})
    local q=r.remotes["G.Req"]
    if not q or #q.responses~=1 or q.responses[1].remote~="G.Resp" or q.responses[1].hits~=8 or math.abs(q.responses[1].medianLatency-0.2)>0.01 then return false,"req "..IN.dbgStr(q or {}) end
    local f=r.remotes["G.Fn"]
    return f and f.invoke and f.invoke.withReturn==8 and f.invoke.measuredDurations==8,"invoke"
end)
RUM.Tests.add("remote sau: phu thuoc A->B, dieu kien state, loai tru nhau",function()
    local calls={}
    for i=1,8 do
        local t=i*10
        calls[#calls+1]={remote="G.Open",clock=t,callIndex=i}
        calls[#calls+1]={remote="G.Buy",clock=t+1,callIndex=100+i,observed=true,outcome=(i>4) and "state_changed" or "failure_message",preState={Coins=(i>4) and 100+i or 10+i}}
    end
    for i=1,8 do calls[#calls+1]={remote="G.Solo",clock=i*10+5.5,callIndex=200+i} end
    local d=IN.remoteDeps(calls,{window=2})
    local e
    for _,x in ipairs(d.edges) do if x.from=="G.Open" and x.to=="G.Buy" then e=x end end
    if not e or e.hits~=8 or e.support~=1 or not e.unlockCandidate then return false,"edge" end
    local c=d.stateConditions[1]
    if not c or c.remote~="G.Buy" or c.key~="Coins" or c.op~=">=" or c.threshold~=105 then return false,"cond "..IN.dbgStr(c or {}) end
    return type(d.exclusion)=="table","excl"
end)
RUM.Tests.add("remote sau: cooldown / rate limit va gia tri->ket qua + ngưỡng",function()
    local calls={}
    local t=0
    for i=1,16 do
        t=t+((i%4==0) and 0.3 or 3)
        local fail=(i%4==0)
        calls[#calls+1]={remote="G.Cd",clock=t,callIndex=i,observed=true,outcome=fail and "failure_message" or "state_changed",
            args={argc=2,values={["1"]=(i%2==0) and "Gold" or "Wood",["2"]=fail and 1 or 50+i}}}
    end
    local r=IN.rateLimits(calls)
    local row=r.remotes[1]
    if not row or not row.cooldownCandidate or row.cooldownCandidate.between[1]>=row.cooldownCandidate.between[2] then return false,"cooldown "..IN.dbgStr(row or {}) end
    local o=IN.argOutcome(calls)
    local f=o.remotes["G.Cd"]
    if not f then return false,"outcome none" end
    local th
    for _,x in ipairs(f.findings) do if x.path=="a2" then th=x.thresholdCandidate end end
    return th and th.op==">=" and th.failN==4,"threshold"
end)
RUM.Tests.add("remote sau: phan bo, bat thuong, nguon goi, vai tro remote, baseline nhieu phien, severity schema, ke hoach fuzz trong mien quan sat",function()
    local calls={}
    for i=1,24 do calls[#calls+1]={remote="G.D",clock=i,callIndex=i,args={argc=1,values={["1"]=(i==24) and 5000 or (10+i%5)}},caller={script="S.Main",func="f"}} end
    local d=IN.argDist(calls)
    local an=d.remotes["G.D"].anomalies
    local gotOut=false
    for _,x in ipairs(an) do if x.kind=="numeric_outlier" then gotOut=true end end
    if not gotOut then return false,"outlier" end
    local cn=IN.callerNorm(calls)
    if cn["G.D"].callers[1].calls~=24 then return false,"caller" end
    local rep={functions={{remote="G.D",calls=24,successRate=1,cycle={period=1}}}}
    local L={}
    for s=1,4 do IN.remoteBaseline(L,"S"..s,1,rep) end
    local bl=IN.remoteBaseline(L,"S5",1,{functions={{remote="G.D",calls=300,successRate=0.1}}})
    if bl.remotes["G.D"].status~="COMPARED" or #bl.remotes["G.D"].deviations<2 then return false,"baseline "..IN.dbgStr(bl.remotes["G.D"]) end
    IN.remoteBaseline(L,"S5",1,rep)
    if #L.remoteBase["G.D"].hist~=5 then return false,"idempotent" end
    local sv=IN.schemaSeverity({changes={{remote="G.D",path="a1",change="removed"},{remote="G.D",path="a2",change="added",after="number|opt"}}})
    if sv.counts.HIGH~=1 or sv.counts.LOW~=1 then return false,"severity" end
    local ar=IN.argRoles(calls)
    local plan=IN.fuzzPlan(ar.remotes["G.D"],{minSuccessInterval=2},{})
    for _,v in ipairs(plan.variants) do if v.to~=nil and tonumber(v.to) and (tonumber(v.to)<10 or tonumber(v.to)>5000) then return false,"ngoai mien" end end
    return plan.spacingSeconds>=2.4 and #plan.variants>=1,"plan"
end)
RUM.Tests.add("remote sau: vai tro remote + dossier tong hop + dong ho client/server",function()
    local f={remote="G.HB",calls=20,measured=20,successRate=0,cycle={kind="periodic",period=5},triggers={}}
    local role=IN.remoteRoles(f,{dynamicPaths={"a1"}},nil,nil)
    if role.role~="anti_cheat_or_heartbeat" then return false,"role "..tostring(role.role) end
    local dos=IN.remoteDossier({session="S",behavior={functions={f}},roles={remotes={}},responses={remotes={}},deps={edges={}},rates={remotes={}},fuzz=true})
    if dos.remotes~=1 or dos.cards[1].role.role~="anti_cheat_or_heartbeat" or dos.omittedRemotes~=0 then return false,"dossier" end
    local ev={}
    for i=1,10 do ev[#ev+1]={clock=i,serverTime=1000+i+0.5+(i*0.00001)} end
    local cs=IN.clockSync(ev)
    return cs.status=="OK" and math.abs(cs.medianOffset-1000.5)<0.01 and IN.clockSync({}).status=="TOO_FEW","clock "..IN.dbgStr(cs)
end)

-- ---------- 18) 7 MODULE QUAN SAT THEM: Action Recorder, UI Lifecycle, Dependency Report, State Change Tracker, Server Response Logger, Failure Analyzer, Function Verifier ----------
do
    local INTERACT={buttonActivated=true,promptTriggered=true,toolActivated=true,toolEquipped=true,toolUnequipped=true,promptShown=true}
    local UI_FIELD={Enabled=true,Visible=true}
    local function ck2(c) return tonumber(c.clock) or tonumber(c.t) or 0 end
    -- ===== 1) Action Recorder: nhat ky thao tac nguoi choi (chi tin hieu UI/input cuc bo), lien ket voi lan goi Remote gan nhat sau do =====
    function IN.actionLog(history,calls,opts)
        opts=opts or {}
        local win=opts.window or 3
        local tl=history and history.eventTimeline
        if type(tl)~="table" or type(tl.events)~="table" or not tl.startedAtClock then
            return {status="NO_TIMELINE",note="Chưa có bản ghi sự kiện cục bộ (cần SCAN/REC để bật Event Recorder)."}
        end
        local t0=tl.startedAtClock
        local acts={}
        for _,e in ipairs(tl.events) do
            if INTERACT[e.kind] then
                acts[#acts+1]={clock=t0+(tonumber(e.t) or 0),kind=e.kind,path=e.path,className=e.className,label=(type(e.value)=="string") and e.value or nil}
            end
        end
        table.sort(acts,function(a,b) return a.clock<b.clock end)
        -- danh sach goi Remote da sap xep de tim lan goi dau tien sau moi hanh dong
        local list={}
        for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil then list[#list+1]=c end end
        table.sort(list,function(a,b) return ck2(a)<ck2(b) end)
        local function firstAfter(t)
            local lo,hi=1,#list
            local ans
            while lo<=hi do
                local mid=math.floor((lo+hi)/2)
                if ck2(list[mid])>=t then ans=mid;hi=mid-1 else lo=mid+1 end
            end
            return ans
        end
        local linked,unlinked=0,0
        local byKind={}
        for _,a in ipairs(acts) do
            byKind[a.kind]=(byKind[a.kind] or 0)+1
            local ix=firstAfter(a.clock)
            local c=ix and list[ix]
            if c and ck2(c)-a.clock<=win then
                a.followedByRemote={remote=tostring(c.remote),delaySeconds=r2(ck2(c)-a.clock),outcome=c.observed and c.outcome or nil}
                linked=linked+1
            else
                unlinked=unlinked+1
            end
        end
        local trunc=0
        if #acts>2000 then
            trunc=#acts-2000
            local keep={}
            for i=#acts-1999,#acts do keep[#keep+1]=acts[i] end
            acts=keep
        end
        return {schema="RUM_V11_ACTION_LOG_V1",total=#acts+trunc,truncatedOldest=trunc,byKind=byKind,linkedToRemoteCall=linked,noNetworkEffect=unlinked,windowSeconds=win,actions=acts,
            note="Chỉ ghi nút/prompt/tool được kích hoạt cục bộ, không ghi phím hay nội dung gõ. 'noNetworkEffect' = hành động không thấy lần gọi Remote nào theo sau trong cửa sổ (có thể do game không cần gọi Remote, hoặc gọi ngoài cửa sổ)."}
    end
    -- ===== 2) UI Lifecycle Tracker: UI xuat hien / bien mat, va cac lan goi Remote xay ra trong luc UI dang hien =====
    function IN.uiLifecycle(history,calls,opts)
        opts=opts or {}
        local win=opts.window or 2
        local tl=history and history.eventTimeline
        if type(tl)~="table" or type(tl.events)~="table" or not tl.startedAtClock then
            return {status="NO_TIMELINE",note="Chưa có bản ghi sự kiện cục bộ."}
        end
        local t0=tl.startedAtClock
        local state={}
        local intervals={}
        local function path(e) return tostring(e.path) end
        for _,g in ipairs(tl.initialGuiState or {}) do
            state[path(g)]={visible=g.value==true,since=t0,className=g.className}
        end
        for _,e in ipairs(tl.events) do
            if e.kind=="property" and UI_FIELD[e.field] then
                local p=path(e)
                local cur=state[p]
                local now=t0+(tonumber(e.t) or 0)
                local nowVisible=e.value==true
                if not cur then
                    state[p]={visible=nowVisible,since=now,className=e.className}
                elseif cur.visible~=nowVisible then
                    if cur.visible then intervals[#intervals+1]={path=p,className=cur.className,shownAt=cur.since,hiddenAt=now,durationSeconds=r2(now-cur.since)} end
                    state[p]={visible=nowVisible,since=now,className=e.className}
                end
            end
        end
        local nowEnd=t0+(tl.elapsedSeconds or 0)
        local stillVisible={}
        for p,s in pairs(state) do
            if s.visible then
                intervals[#intervals+1]={path=p,className=s.className,shownAt=s.since,hiddenAt=nil,durationSeconds=r2(nowEnd-s.since),stillVisibleAtEnd=true}
                stillVisible[#stillVisible+1]=p
            end
        end
        table.sort(intervals,function(a,b) return a.shownAt<b.shownAt end)
        local list={}
        for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil then list[#list+1]=c end end
        local linkedCount=0
        for _,iv in ipairs(intervals) do
            local hideAt=iv.hiddenAt or nowEnd
            local calledDuring={}
            local seen={}
            for _,c in ipairs(list) do
                local t=ck2(c)
                if t>=iv.shownAt-win and t<=hideAt+win and not seen[tostring(c.remote)] then
                    seen[tostring(c.remote)]=true;calledDuring[#calledDuring+1]=tostring(c.remote)
                    if #calledDuring>=6 then break end
                end
            end
            if #calledDuring>0 then iv.remoteCallsDuring=calledDuring;linkedCount=linkedCount+1 end
        end
        local trunc=0
        if #intervals>1000 then
            trunc=#intervals-1000
            local keep={}
            for i=#intervals-999,#intervals do keep[#keep+1]=intervals[i] end
            intervals=keep
        end
        return {schema="RUM_V11_UI_LIFECYCLE_V1",total=#intervals+trunc,truncatedOldest=trunc,intervals=intervals,stillVisibleAtEnd=stillVisible,windowSeconds=win,withRemoteCallsDuring=linkedCount,
            note="Chỉ theo dõi thuộc tính Enabled/Visible của GuiObject/LayerCollector. Thời gian là tương đối trong cửa sổ ghi; không đọc nội dung UI."}
    end
    -- ===== 3) Dependency Analyzer: bao cao gon ve dieu kien cua tung chuc nang (ghep remoteDeps + UI) =====
    function IN.dependencyReport(deps,uiLife,opts)
        deps=deps or {}
        local byTo={}
        for _,e in ipairs(deps.edges or {}) do
            byTo[e.to]=byTo[e.to] or {}
            table.insert(byTo[e.to],{type="precedingRemote",requires=e.from,support=e.support,hits=e.hits,confidence=e.confidence,unlockCandidate=e.unlockCandidate or nil})
        end
        for _,c in ipairs(deps.stateConditions or {}) do
            byTo[c.remote]=byTo[c.remote] or {}
            table.insert(byTo[c.remote],{type="stateCondition",key=c.key,op=c.op,threshold=c.threshold,confidence=c.confidence})
        end
        if type(uiLife)=="table" and type(uiLife.intervals)=="table" then
            local uiFor={}
            for _,iv in ipairs(uiLife.intervals) do
                for _,rm in ipairs(iv.remoteCallsDuring or {}) do
                    uiFor[rm]=uiFor[rm] or {}
                    uiFor[rm][iv.path]=(uiFor[rm][iv.path] or 0)+1
                end
            end
            for rm,m in pairs(uiFor) do
                byTo[rm]=byTo[rm] or {}
                local best,bestN
                for p,n in pairs(m) do if not bestN or n>bestN then best,bestN=p,n end end
                if best then table.insert(byTo[rm],{type="uiVisibleDuring",path=best,timesObserved=bestN,confidence="LOW"}) end
            end
        end
        local remotes={}
        local names={}
        for rm in pairs(byTo) do names[#names+1]=rm end
        table.sort(names)
        for _,rm in ipairs(names) do remotes[rm]={requirements=cap(byTo[rm],10)} end
        return {schema="RUM_V11_DEPENDENCY_REPORT_V1",remotes=remotes,exclusion=deps.exclusion,
            note="Mỗi điều kiện là tương quan quan sát (thứ tự, ngưỡng state, hoặc UI đang hiện), không phải xác nhận từ code game."}
    end
    -- ===== 4) State Change Tracker: nhat ky thay doi du lieu theo thoi gian, gan nguyen nhan gan nhat neu co =====
    function IN.stateChangeLog(ST,actionLog,calls,opts)
        opts=opts or {}
        local win=opts.window or 3
        local log=ST and ST.log
        if type(log)~="table" then return {status="NO_STATE_LOG"} end
        local acts={}
        if type(actionLog)=="table" and type(actionLog.actions)=="table" then for _,a in ipairs(actionLog.actions) do acts[#acts+1]=a end end
        table.sort(acts,function(a,b) return a.clock<b.clock end)
        local list={}
        for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil then list[#list+1]=c end end
        table.sort(list,function(a,b) return ck2(a)<ck2(b) end)
        local function lastBefore(arr,getT,t)
            local lo,hi=1,#arr
            local ans
            while lo<=hi do
                local mid=math.floor((lo+hi)/2)
                if getT(arr[mid])<=t then ans=mid;lo=mid+1 else hi=mid-1 end
            end
            return ans and arr[ans] or nil
        end
        local out,freq={}, {}
        local n=0
        for i=math.max(1,#log-5000),#log do
            local e=log[i]
            if type(e)=="table" and e.c~=nil then
                n=n+1
                local t=tonumber(e.c) or 0
                freq[tostring(e.k)]=(freq[tostring(e.k)] or 0)+1
                local cause
                local lc=lastBefore(list,ck2,t)
                local la=lastBefore(acts,function(x) return x.clock end,t)
                if lc and t-ck2(lc)<=win then cause={type="remoteCall",remote=tostring(lc.remote),delaySeconds=r2(t-ck2(lc))}
                elseif la and t-la.clock<=win then cause={type="action",kind=la.kind,delaySeconds=r2(t-la.clock)}
                else cause={type="no_observed_cause"} end
                if #out<3000 then out[#out+1]={key=tostring(e.k),from=plain(e.from),to=plain(e.to),clock=r2(t),cause=cause} end
            end
        end
        local fl={}
        for k,c in pairs(freq) do fl[#fl+1]={key=k,changes=c} end
        table.sort(fl,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
        local noCause=0
        for _,e in ipairs(out) do if e.cause.type=="no_observed_cause" then noCause=noCause+1 end end
        -- Giam nhieu (P0): phat hien key "nhay qua lai" (A->B->A rat nhanh, lap lai) va key tan suat cao bat thuong (co the la bo dem/nen)
        local flickerCount={}
        for i=1,#out-1 do
            local e1,e2=out[i],out[i+1]
            if e1.key==e2.key and (e2.clock-e1.clock)<=1.5 and tostring(e1.from)==tostring(e2.to) and tostring(e1.to)==tostring(e2.from) then
                flickerCount[e1.key]=(flickerCount[e1.key] or 0)+1
            end
        end
        local freqMedian
        do
            local vals={}
            for _,r in ipairs(fl) do vals[#vals+1]=r.changes end
            table.sort(vals)
            if #vals>0 then freqMedian=vals[math.ceil(#vals/2)] end
        end
        local noiseFlags={}
        for _,r in ipairs(fl) do
            local reasons={}
            if (flickerCount[r.key] or 0)>=3 then reasons[#reasons+1]="nhay qua lai lien tuc (flicker)" end
            if freqMedian and freqMedian>0 and r.changes>=20 and r.changes>=5*freqMedian then reasons[#reasons+1]="tan suat cao bat thuong, co the la bo dem/nen" end
            if #reasons>0 then noiseFlags[#noiseFlags+1]={key=r.key,changes=r.changes,reasons=reasons} end
        end
        local noisyKeys={}
        for _,nf in ipairs(noiseFlags) do noisyKeys[nf.key]=true end
        local cleanCount=0
        for _,e in ipairs(out) do if not noisyKeys[e.key] then cleanCount=cleanCount+1 end end
        return {schema="RUM_V11_STATE_CHANGES_V1",totalInWindow=n,changes=out,byKeyFrequency=cap(fl,60),noObservedCause=noCause,windowSeconds=win,
            noiseFlags=noiseFlags,noisyKeysCount=#noiseFlags,cleanChangesCount=cleanCount,
            note="cause suy ra từ lần gọi Remote hoặc hành động gần nhất trước đó trong cửa sổ; 'no_observed_cause' có thể do server tự thay đổi (nền, NPC, người chơi khác, thời gian). noiseFlags đánh dấu các key nhảy qua lại liên tục hoặc tần suất bất thường — có thể là bộ đếm nền/giao diện nhấp nháy, nên xem xét giảm trọng số khi phân tích."}
    end
    -- ===== 5) Server Response Logger: nhat ky cac su kien server->client, phan loai phan hoi / day tin tu server =====
    function IN.serverResponseLog(incoming,responsesCorr,opts)
        opts=opts or {}
        local list={}
        for _,e in ipairs(incoming or {}) do if type(e)=="table" and e.remote~=nil and (tonumber(e.clock) or tonumber(e.t)) then list[#list+1]=e end end
        table.sort(list,function(a,b) return (tonumber(a.clock) or a.t)<(tonumber(b.clock) or b.t) end)
        local isReply={}
        if type(responsesCorr)=="table" then
            for _,entry in pairs(responsesCorr.remotes or {}) do
                for _,r in ipairs(entry.responses or {}) do if r.confidence=="MEDIUM" then isReply[r.remote]=true end end
            end
        end
        local out,counts={}, {}
        for i,e in ipairs(list) do
            local rm=tostring(e.remote)
            local c=counts[rm]
            if not c then c={remote=rm,events=0,firstClock=tonumber(e.clock) or e.t};counts[rm]=c end
            c.events=c.events+1;c.lastClock=tonumber(e.clock) or e.t
            if i<=3000 then
                out[#out+1]={n=i,clock=tonumber(e.clock) or e.t,remote=rm,className=e.className,args=plain(e.args),argsText=e.argsText,
                    classification=isReply[rm] and "likely_reply_to_request" or "unsolicited_push"}
            end
        end
        local cl={}
        for _,c in ipairs(list) do end
        local summary={}
        for rm,c in pairs(counts) do
            local n=c.events
            local span=(c.lastClock or 0)-(c.firstClock or 0)
            summary[#summary+1]={remote=rm,events=n,avgIntervalSeconds=(n>1 and span>0) and r2(span/(n-1)) or nil,classification=isReply[rm] and "likely_reply_to_request" or "unsolicited_push"}
        end
        table.sort(summary,function(a,b) if a.events~=b.events then return a.events>b.events end return a.remote<b.remote end)
        return {schema="RUM_V11_SERVER_RESPONSE_LOG_V1",total=#list,events=out,truncated=(#list>3000) and (#list-3000) or 0,summary=cap(summary,100),
            note="likely_reply_to_request dựa trên tương quan thời gian với lần gọi đi (xem Remote_Graph requestResponse); unsolicited_push là sự kiện server tự gửi, không thấy lần gọi tương ứng gần đó."}
    end
    -- ===== 6) Failure Analyzer: phan loai nguyen nhan that bai tung lan goi =====
    function IN.failureAnalysis(calls,rates)
        local rateByRemote={}
        for _,r in ipairs((rates and rates.remotes) or {}) do rateByRemote[r.remote]=r end
        local list={}
        for _,c in ipairs(calls or {}) do if type(c)=="table" and c.remote~=nil and c.observed==true then list[#list+1]=c end end
        table.sort(list,function(a,b) return ck2(a)<ck2(b) end)
        local lastOkAt={}
        local byRemote,reasonTotals={}, {}
        for _,c in ipairs(list) do
            local rm=tostring(c.remote)
            if c.outcome=="state_changed" then lastOkAt[rm]=ck2(c)
            elseif c.outcome=="failure_message" then
                local entry=byRemote[rm]
                if not entry then entry={remote=rm,failures=0,reasons={}};byRemote[rm]=entry end
                entry.failures=entry.failures+1
                local reason,detail="unknown",nil
                local noticeText
                for _,nt in ipairs(type(c.notices)=="table" and c.notices or {}) do if type(nt)=="table" and nt.kind=="failure" and nt.text then noticeText=tostring(nt.text):sub(1,80);break end end
                local rr=rateByRemote[rm]
                local sinceLast=lastOkAt[rm] and (ck2(c)-lastOkAt[rm]) or nil
                if rr and rr.minSuccessInterval and sinceLast and sinceLast<rr.minSuccessInterval*0.8 then
                    reason="rate_limited_suspected";detail=("cách lần thành công gần nhất %.2fs, trong khi tối thiểu quan sát được là %.2fs"):format(sinceLast,rr.minSuccessInterval)
                elseif noticeText then
                    reason="server_notice";detail=noticeText
                elseif type(c.stateDiff)~="table" or next(c.stateDiff)==nil then
                    reason="silent_no_state_no_notice"
                end
                entry.reasons[reason]=(entry.reasons[reason] or 0)+1
                reasonTotals[reason]=(reasonTotals[reason] or 0)+1
                if #(entry.examples or {})==nil then end
                entry.examples=entry.examples or {}
                if #entry.examples<3 then entry.examples[#entry.examples+1]={callIndex=c.callIndex,clock=r2(ck2(c)),detail=detail,sinceLastSuccessSeconds=sinceLast and r2(sinceLast) or nil} end
            end
        end
        local out={}
        for rm,e in pairs(byRemote) do
            local rl={}
            for r,n in pairs(e.reasons) do rl[#rl+1]={reason=r,count=n} end
            table.sort(rl,function(a,b) if a.count~=b.count then return a.count>b.count end return a.reason<b.reason end)
            out[#out+1]={remote=rm,failures=e.failures,reasons=rl,examples=e.examples}
        end
        table.sort(out,function(a,b) if a.failures~=b.failures then return a.failures>b.failures end return a.remote<b.remote end)
        local tl={}
        for r,n in pairs(reasonTotals) do tl[#tl+1]={reason=r,count=n} end
        table.sort(tl,function(a,b) if a.count~=b.count then return a.count>b.count end return a.reason<b.reason end)
        return {schema="RUM_V11_FAILURE_ANALYSIS_V1",remotes=cap(out,100),reasonTotals=tl,
            note="rate_limited_suspected là ước lượng từ khoảng cách so với lần thành công gần nhất; server_notice lấy nguyên văn thông báo game hiển thị; silent_no_state_no_notice là thất bại không có dấu hiệu quan sát được nào."}
    end
    -- ===== 7) Function Verifier: xac minh chuc nang co THUC SU hoat dong (co bang chung do duoc), khong chi la "da goi" =====
    function IN.functionVerifier(behavior,failures,opts)
        opts=opts or {}
        local minSamples=opts.minSamples or 3
        local failByRemote={}
        for _,f in ipairs((failures and failures.remotes) or {}) do failByRemote[f.remote]=f end
        local out={}
        for _,f in ipairs((behavior and behavior.functions) or {}) do
            local v={remote=f.remote,calls=f.calls,measured=f.measured}
            local hasStateEvidence=type(f.stateKeysChanged)=="table" and #f.stateKeysChanged>0
            if f.calls==0 then v.verdict="NOT_CALLED";v.basis="Remote chưa được gọi lần nào trong phiên."
            elseif f.measured==0 then v.verdict="CALLED_NOT_VERIFIED";v.basis="Đã gọi nhưng chưa đo được kết quả nào (giới hạn quan sát hoặc quá ít thời gian)."
            elseif f.measured<minSamples then v.verdict="INSUFFICIENT_SAMPLES";v.basis=("Chỉ đo được %d lần (<%d): chưa đủ để kết luận."):format(f.measured,minSamples)
            elseif (f.successRate or 0)>=0.5 and hasStateEvidence then
                v.verdict="VERIFIED_WORKING";v.basis=("%d/%d lần đo đổi state thật (khóa: %s)."):format(math.floor((f.successRate or 0)*f.measured+0.5),f.measured,table.concat((function() local t={} for _,k in ipairs(f.stateKeysChanged) do t[#t+1]=k.name end return t end)(),","))
            elseif (f.successRate or 0)==0 then
                local fe=failByRemote[f.remote]
                v.verdict="VERIFIED_FAILING";v.basis="Mọi lần đo đều thất bại."
                if fe then v.topFailureReason=fe.reasons[1] and fe.reasons[1].reason end
            else
                v.verdict="PARTIALLY_WORKING";v.basis=("Tỉ lệ đổi state %d%%, chưa ổn định."):format(math.floor((f.successRate or 0)*100+0.5))
            end
            v.confidence=f.confidence and f.confidence.level or nil
            out[#out+1]=v
        end
        local cnt={}
        for _,v in ipairs(out) do cnt[v.verdict]=(cnt[v.verdict] or 0)+1 end
        table.sort(out,function(a,b) return a.remote<b.remote end)
        return {schema="RUM_V11_FUNCTION_VERIFICATION_V1",summary=cnt,functions=out,
            note="Xác minh dựa trên quan sát phía client trong phiên này: thay đổi state thật đo được, không chỉ việc lời gọi được gửi đi. VERIFIED_* không chứng minh server xử lý đúng logic nghiệp vụ, chỉ xác nhận có/không có hiệu ứng quan sát được."}
    end
end


RUM.Tests.add("module them: Action Recorder - nhat ky thao tac, lien ket voi lan goi Remote sau do",function()
    local tl={startedAtClock=100,elapsedSeconds=20,events={
        {t=1,kind="buttonActivated",path="G.BuyBtn",className="TextButton",value="Mua"},
        {t=10,kind="promptTriggered",path="G.Prompt",className="ProximityPrompt"},
    }}
    local calls={{remote="Game.Buy",clock=101.5,observed=true,outcome="state_changed"},{remote="Game.Far",clock=200,observed=true}}
    local r=IN.actionLog({eventTimeline=tl},calls,{window=3})
    if r.total~=2 or r.linkedToRemoteCall~=1 or r.noNetworkEffect~=1 then return false,"log "..IN.dbgStr(r) end
    if r.actions[1].followedByRemote==nil or r.actions[1].followedByRemote.remote~="Game.Buy" then return false,"link" end
    return r.actions[2].followedByRemote==nil,"unlinked"
end)
RUM.Tests.add("module them: UI Lifecycle Tracker - UI hien/an, ghep voi lan goi Remote trong luc hien",function()
    local tl={startedAtClock=0,elapsedSeconds=30,initialGuiState={},events={
        {t=1,kind="property",path="G.Shop",className="Frame",field="Visible",value=true},
        {t=9,kind="property",path="G.Shop",className="Frame",field="Visible",value=false},
        {t=15,kind="property",path="G.Menu",className="Frame",field="Visible",value=true},
    }}
    local calls={{remote="Game.Buy",clock=5,observed=true}}
    local r=IN.uiLifecycle({eventTimeline=tl},calls,{window=1})
    local shop,menu
    for _,iv in ipairs(r.intervals) do if iv.path=="G.Shop" then shop=iv elseif iv.path=="G.Menu" then menu=iv end end
    if not shop or shop.durationSeconds~=8 or not shop.remoteCallsDuring or shop.remoteCallsDuring[1]~="Game.Buy" then return false,"shop "..IN.dbgStr(shop or {}) end
    return menu and menu.stillVisibleAtEnd==true and menu.durationSeconds==15,"menu "..IN.dbgStr(menu or {})
end)
RUM.Tests.add("module them: Dependency Report - gop phu thuoc remote + dieu kien state + UI dang hien",function()
    local deps={edges={{from="Game.Open",to="Game.Buy",support=1,hits=5,confidence="MEDIUM"}},stateConditions={{remote="Game.Buy",key="Coins",op=">=",threshold=100,confidence="LOW"}}}
    local uiLife={intervals={{path="G.Shop",remoteCallsDuring={"Game.Buy"}}}}
    local r=IN.dependencyReport(deps,uiLife)
    local reqs=r.remotes["Game.Buy"].requirements
    local types={}
    for _,x in ipairs(reqs) do types[x.type]=true end
    return types.precedingRemote and types.stateCondition and types.uiVisibleDuring,"deps "..IN.dbgStr(reqs)
end)
RUM.Tests.add("module them: State Change Tracker - gan nguyen nhan gan nhat (remote/action/khong ro)",function()
    local ST={log={{c=5.2,k="Coins",from=1,to=2},{c=50,k="Coins",from=2,to=3}}}
    local acts={actions={{clock=4,kind="buttonActivated"}}}
    local calls={{remote="Game.Buy",clock=5,observed=true}}
    local r=IN.stateChangeLog(ST,acts,calls,{window=3})
    if r.changes[1].cause.type~="remoteCall" or r.changes[1].cause.remote~="Game.Buy" then return false,"remote cause "..IN.dbgStr(r.changes[1]) end
    return r.changes[2].cause.type=="no_observed_cause" and r.noObservedCause==1,"no cause"
end)
RUM.Tests.add("module them: Server Response Logger - phan biet phan hoi / day tin khong xin",function()
    local inc={{remote="Game.Result",clock=1},{remote="Game.Broadcast",clock=5}}
    local corr={remotes={["Game.Req"]={responses={{remote="Game.Result",confidence="MEDIUM"}}}}}
    local r=IN.serverResponseLog(inc,corr)
    local a,b
    for _,e in ipairs(r.summary) do if e.remote=="Game.Result" then a=e elseif e.remote=="Game.Broadcast" then b=e end end
    return a.classification=="likely_reply_to_request" and b.classification=="unsolicited_push","class "..IN.dbgStr({a,b})
end)
RUM.Tests.add("module them: Failure Analyzer - rate_limited_suspected / server_notice / silent",function()
    local calls={
        {remote="Game.Cd",clock=1,observed=true,outcome="state_changed"},
        {remote="Game.Cd",clock=1.2,observed=true,outcome="failure_message",notices={}},
        {remote="Game.Cd",clock=20,observed=true,outcome="failure_message",notices={{kind="failure",text="Not enough coins"}}},
        {remote="Game.Cd",clock=30,observed=true,outcome="failure_message",notices={}},
    }
    local rates={remotes={{remote="Game.Cd",minSuccessInterval=5}}}
    local r=IN.failureAnalysis(calls,rates)
    local e=r.remotes[1]
    local rs={}
    for _,x in ipairs(e.reasons) do rs[x.reason]=x.count end
    return rs.rate_limited_suspected==1 and rs.server_notice==1 and rs.silent_no_state_no_notice==1,"reasons "..IN.dbgStr(rs)
end)
RUM.Tests.add("module them: Function Verifier - VERIFIED_WORKING / VERIFIED_FAILING / chua du mau / chua goi",function()
    local behavior={functions={
        {remote="G.Work",calls=10,measured=8,successRate=0.75,stateKeysChanged={{name="Coins"}},confidence={level="HIGH"}},
        {remote="G.Fail",calls=5,measured=5,successRate=0,stateKeysChanged={}},
        {remote="G.Few",calls=2,measured=2,successRate=1,stateKeysChanged={{name="X"}}},
        {remote="G.Never",calls=0,measured=0},
    }}
    local fails={remotes={{remote="G.Fail",reasons={{reason="server_notice",count=5}}}}}
    local r=IN.functionVerifier(behavior,fails)
    local by={}
    for _,v in ipairs(r.functions) do by[v.remote]=v end
    if by["G.Work"].verdict~="VERIFIED_WORKING" then return false,"work" end
    if by["G.Fail"].verdict~="VERIFIED_FAILING" or by["G.Fail"].topFailureReason~="server_notice" then return false,"fail" end
    if by["G.Few"].verdict~="INSUFFICIENT_SAMPLES" then return false,"few" end
    return by["G.Never"].verdict=="NOT_CALLED","never"
end)

-- ---------- Benchmark: cung bo du lieu QA tong hop co dap an dung (hat giong co dinh) ----------
RUM.Bench=(function()
local B={VERSION="1.0"}
local function lcg(seed)
    local s=seed
    return function()
        s=(s*1103515245+12345)%2147483648
        return s/2147483648
    end
end
-- Bo du lieu tong hop: moi lan goi G.Buy tru dung cost; chen san n so am va n ngoai le o vi tri da biet
function B.dataset(seed,n)
    local rnd=lcg(seed or 1)
    n=n or 60
    local calls,truth={}, {negative={},outlier={}}
    local coins=10000
    for i=1,n do
        local cost=25
        local after=coins-cost
        local isNeg,isOut=false,false
        if i%17==0 then after=-1-rnd()*5;isNeg=true;truth.negative[i]=true
        elseif i%13==0 then after=coins-cost*9;isOut=true;truth.outlier[i]=true end
        calls[#calls+1]={remote="G.Buy",observed=true,clock=i,callIndex=i,latency=0.1+rnd()*0.2,settle=0.5,
            args={argc=1,values={["1"]=i}},preState={Coins=coins},stateDiff={Coins={before=coins,after=after}}}
        coins=isNeg and 10000 or after
        if coins<500 then coins=10000 end
    end
    return calls,truth
end
local function sig(t)
    local parts={}
    for _,a in ipairs(t) do parts[#parts+1]=tostring(a.type).."@"..tostring(a.clock) end
    table.sort(parts)
    return table.concat(parts,";")
end
-- repeats: so lan chay lai de do on dinh (chu ky ket qua phai giong nhau)
function B.run(opts)
    opts=opts or {}
    local seed,n,repeats=opts.seed or 7,opts.n or 60,opts.repeats or 3
    local calls,truth=B.dataset(seed,n)
    local out={dataset={seed=seed,calls=#calls,injectedNegative=0,injectedOutlier=0}}
    for _ in pairs(truth.negative) do out.dataset.injectedNegative=out.dataset.injectedNegative+1 end
    for _ in pairs(truth.outlier) do out.dataset.injectedOutlier=out.dataset.injectedOutlier+1 end
    local sigs,times,an={}, {}, nil
    for r=1,repeats do
        local t0=os.clock()
        an=IN.anomalies(calls,{},nil)
        times[#times+1]=os.clock()-t0
        sigs[#sigs+1]=sig(an)
    end
    local stable=true
    for i=2,#sigs do if sigs[i]~=sigs[1] then stable=false end end
    local tp,fp,found={}, 0,0
    for _,a in ipairs(an) do
        local idx=tonumber(a.clock)
        local isTruth=idx and (truth.negative[idx] or truth.outlier[idx])
        if a.type=="negative_balance" or a.type=="delta_outlier" or a.type=="breaks_constant" then
            if isTruth then tp[idx]=true else fp=fp+1 end
        end
    end
    for _ in pairs(tp) do found=found+1 end
    local total=out.dataset.injectedNegative+out.dataset.injectedOutlier
    out.accuracy={truePositive=found,falsePositive=fp,injected=total,
        recall=total>0 and math.floor(found/total*100+0.5)/100 or nil,
        precision=(found+fp)>0 and math.floor(found/(found+fp)*100+0.5)/100 or nil}
    local mn,mx,sum=math.huge,0,0
    for _,t in ipairs(times) do if t<mn then mn=t end if t>mx then mx=t end sum=sum+t end
    out.speedMs={min=math.floor(mn*1e5+0.5)/100,mean=math.floor(sum/#times*1e5+0.5)/100,max=math.floor(mx*1e5+0.5)/100}
    out.stability={repeats=repeats,identical=stable}
    -- do chinh xac chon mo hinh tren ham da biet
    local fam={{"const",function(x) return 40 end},{"linear",function(x) return 5+3*x end},{"quad",function(x) return x*x end}}
    local ok,tot={}, 0
    local rnd=lcg(seed+1)
    local right=0
    for _,f in ipairs(fam) do
        local xs,ys={}, {}
        for x=1,12 do xs[#xs+1]=x;ys[#ys+1]=f[2](x)+(rnd()-0.5)*0.2 end
        if RUM.Deep and RUM.Deep.selectModel then
            local sel=RUM.Deep.selectModel(xs,ys,5,3)
            tot=tot+1
            -- khong co mo hinh nao thang hang so => ket luan 'khong phu thuoc' (nil)
            if (f[1]=="const" and sel==nil) or (sel and sel.model==f[1]) then right=right+1 end
        end
    end
    out.modelSelection={correct=right,of=tot}
    out.integrity=IN.integrity(calls,2).issueCount
    out.status="BENCHMARK_SYNTHETIC"
    out.note="Chạy trên dữ liệu tổng hợp có đáp án; không thay thế đo trên game thật. Thời gian là os.clock của môi trường hiện tại."
    return out
end
RUM.Tests.add("bench: bo du lieu QA tong hop co dap an -> thu hoi/chinh xac/on dinh",function()
    local r=B.run({seed=7,n=60,repeats=3})
    if r.accuracy.recall~=1 then return false,"recall "..tostring(r.accuracy.recall) end
    if r.accuracy.falsePositive~=0 then return false,"fp "..tostring(r.accuracy.falsePositive) end
    if not r.stability.identical then return false,"khong on dinh" end
    return r.modelSelection.correct==r.modelSelection.of,"mo hinh "..tostring(r.modelSelection.correct)
end)
return B
end)()

return IN
end)()

