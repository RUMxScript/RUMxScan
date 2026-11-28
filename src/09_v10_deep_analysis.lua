-- ======================= V10: ORCHESTRATOR + 3 VAI TRO AI (KHONG CO UI) =======================
-- Core doc lap UI: khong tao Instance. UI chi goi cac ham M.* ben duoi.
-- Quy tac: scanner V9 chay doc lap; AI chi goi khi co nhiem vu; key luu file ngoai source; ma AI chi duoc
-- lint + compile (khong goi ham) truoc khi ghi file; xuat Lua chi sau khi tu choi/duoc nghiem thu.

-- =====================================================================
-- RUM DEEP ANALYSIS (V10.2): phan tich sau tu du lieu CLIENT quan sat duoc. RUM tu tinh, khong ton AI.
--   Moi ket luan la TUONG QUAN QUAN SAT (client side), khong chung minh logic server. Nhan HYPOTHESIS ro rang.
--   1 diff Scan1->Scan2 theo thuoc tinh        2 tuong quan Remote -> state key (loc nen)
--   3 duong co so nhieu (nen)                   4 hinh dang tham so Remote + doi chieu ma AI viet
--   5 khoa mo giao dien (gia thuyet)            6 diem tin cay co giai thich (A/B/C)
--   7 mau thuan + nguong dieu kien an           8 do phu + yeu cau playtest cu the
--   9 tri thuc lien phien (ledger)              10 hoi quy giua phien ban game
-- =====================================================================
RUM.Deep=(function()
local DA={VERSION="1.0",last=nil}
local U=RUM.Util
local count=U.count

local function lastSeg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
local function argGroupOf(c)
    local t=tostring(c.argsText or ""):gsub("%-?%d+%.?%d*","#")
    return tostring(c.method or "?").."("..t:sub(1,60)..")"
end
local function valid(c) return c.observed==true and not c.concurrentCalls end
local function round2(n) return math.floor(n*100+0.5)/100 end

-- ---------- diem tin cay co giai thich ----------
-- n: so lan lap (>=3 moi dang ke) | rate: ty le nhat quan | scans: so lan quet da gop | sessions: so phien da thay
function DA.score(n,rate,scans,sessions,ambient,contradicted)
    local reps=math.min(n,6)/6*40
    local cons=math.max(0,math.min(1,rate))*30
    local cov=math.min(math.max(scans,0),3)/3*10+math.min(math.max((sessions or 1)-1,0),2)/2*5
    local base=ambient and 0 or 15
    local pen=contradicted and 20 or 0
    local s=math.max(0,math.min(100,math.floor(reps+cons+cov+base-pen+0.5)))
    local grade=(s>=75 and n>=3) and "A" or (s>=50 and "B" or "C")
    return {score=s,grade=grade,parts={repeats=round2(reps),consistency=round2(cons),coverage=round2(cov),baseline=base,contradictionPenalty=pen},
        note="Diem the hien muc bang chung phia client; KHONG chung minh logic server."}
end

-- ---------- hinh dang tham so ----------
local function typeOfEnc(v)
    local t=type(v)
    if t=="table" then
        if v._t then return tostring(v._t) end
        if v.type=="InstanceRef" then return "Instance" end
        if v.x and v.y and v.z then return "Vector3" end
        return "table"
    end
    return t
end
function DA.argShapes(calls)
    local out={}
    for _,c in ipairs(calls) do
        if c.args and type(c.args.values)=="table" then
            local key=tostring(c.remote)
            local sh=out[key]
            if not sh then sh={calls=0,argcMin=1e9,argcMax=0,positions={},name=lastSeg(key)};out[key]=sh end
            sh.calls=sh.calls+1
            local argc=tonumber(c.args.argc) or 0
            sh.argcMin=math.min(sh.argcMin,argc);sh.argcMax=math.max(sh.argcMax,argc)
            for i=1,math.min(argc,16) do
                local v=c.args.values[tostring(i)]
                local p=sh.positions[i]
                if not p then p={types={},samples=0,distinct={},distinctN=0};sh.positions[i]=p end
                p.samples=p.samples+1
                local ty=typeOfEnc(v)
                p.types[ty]=(p.types[ty] or 0)+1
                if type(v)=="number" then
                    if p.min==nil or v<p.min then p.min=v end
                    if p.max==nil or v>p.max then p.max=v end
                elseif type(v)=="string" then
                    p.lenMax=math.max(p.lenMax or 0,#v)
                end
                if (type(v)=="number" or type(v)=="string" or type(v)=="boolean") and p.distinctN<=12 then
                    local k=tostring(v):sub(1,40)
                    if not p.distinct[k] then p.distinct[k]=true;p.distinctN=p.distinctN+1 end
                end
            end
        end
    end
    for _,sh in pairs(out) do
        if sh.argcMin==1e9 then sh.argcMin=0 end
        for _,p in pairs(sh.positions) do
            p.enum=(p.samples>=5 and p.distinctN<=8) or nil
            local vals={}
            for k in pairs(p.distinct) do vals[#vals+1]=k end
            table.sort(vals)
            p.values=p.enum and vals or nil
            p.distinct=nil
        end
    end
    return out
end
local function shapeByName(shapes,name)
    for _,sh in pairs(shapes or {}) do if sh.name==name then return sh end end
    return nil
end

-- ---------- doi chieu ma voi hinh dang da quan sat ----------
local function splitArgs(text)
    local out,depth,cur,i,n={}, 0,{},1,#text
    local inStr
    while i<=n do
        local ch=text:sub(i,i)
        if inStr then
            cur[#cur+1]=ch
            if ch=="\\" then i=i+1;cur[#cur+1]=text:sub(i,i)
            elseif ch==inStr then inStr=nil end
        elseif ch=='"' or ch=="'" then inStr=ch;cur[#cur+1]=ch
        elseif ch=="(" or ch=="{" or ch=="[" then depth=depth+1;cur[#cur+1]=ch
        elseif ch==")" or ch=="}" or ch=="]" then depth=depth-1;cur[#cur+1]=ch
        elseif ch=="," and depth==0 then out[#out+1]=table.concat(cur);cur={}
        else cur[#cur+1]=ch end
        i=i+1
    end
    local last=table.concat(cur)
    if last:match("%S") then out[#out+1]=last end
    for k,v in ipairs(out) do out[k]=v:gsub("^%s+",""):gsub("%s+$","") end
    return out
end
local function classifyLiteral(a)
    if a:match("^%-?%d") then return "number",tonumber(a) end
    if a:sub(1,1)=='"' or a:sub(1,1)=="'" then return "string",nil end
    if a=="true" or a=="false" then return "boolean",nil end
    if a=="nil" then return "nil",nil end
    if a:sub(1,1)=="{" then return "table",nil end
    return nil,nil   -- bieu thuc/bien: khong kiem tra duoc
end
local function remoteNameBefore(prefix)
    local s=prefix:gsub("%s+$","")
    local n=s:match('WaitForChild%(%s*["\']([^"\']+)["\']%s*%)$') or s:match('FindFirstChild%(%s*["\']([^"\']+)["\']%s*%)$')
        or s:match('%[%s*["\']([^"\']+)["\']%s*%]$') or s:match("([%w_]+)$")
    return n
end
function DA.checkCode(source,shapes)
    local out={}
    if type(source)~="string" or not shapes then return out end
    local pos=1
    while true do
        local a,b,method=source:find(":(%a+)%(",pos)
        if not a then break end
        pos=b+1
        if method=="FireServer" or method=="InvokeServer" then
            local before=source:sub(math.max(1,a-120),a-1)
            local name=remoteNameBefore(before)
            -- lay phan trong ngoac, can bang ngoac
            local depth,j,inStr=1,b+1,nil
            while j<=#source and depth>0 do
                local ch=source:sub(j,j)
                if inStr then
                    if ch=="\\" then j=j+1 elseif ch==inStr then inStr=nil end
                elseif ch=='"' or ch=="'" then inStr=ch
                elseif ch=="(" then depth=depth+1
                elseif ch==")" then depth=depth-1 end
                j=j+1
            end
            local inner=source:sub(b+1,j-2)
            local line=select(2,source:sub(1,a):gsub("\n","\n"))+1
            local function add(sev,msg) out[#out+1]={severity=sev,rule="observed_shape",line=line,message=msg} end
            local sh=name and shapeByName(shapes,name)
            if not name then add("warning","Khong xac dinh duoc ten Remote de doi chieu.")
            elseif not sh then add("warning",("Remote '%s' chua tung duoc quan sat khi choi: tham so chua the doi chieu."):format(name))
            else
                local args=splitArgs(inner)
                if #args<sh.argcMin or #args>sh.argcMax then
                    add("warning",("Remote '%s': ma truyen %d tham so, da quan sat %d-%d."):format(name,#args,sh.argcMin,sh.argcMax))
                end
                for i,arg in ipairs(args) do
                    local ty,num=classifyLiteral(arg)
                    local p=sh.positions[i]
                    if ty and p and p.samples>=3 then
                        if not p.types[ty] then
                            local seen={}
                            for t in pairs(p.types) do seen[#seen+1]=t end
                            table.sort(seen)
                            add("warning",("Remote '%s' tham so %d: ma dung %s, da quan sat %s."):format(name,i,ty,table.concat(seen,"/")))
                        elseif ty=="number" and num and p.min and p.max and p.samples>=5 and (num<p.min or num>p.max) then
                            add("warning",("Remote '%s' tham so %d: gia tri %s ngoai khoang da quan sat [%s, %s]."):format(name,i,tostring(num),tostring(p.min),tostring(p.max)))
                        end
                    end
                end
            end
        end
    end
    return out
end
-- hinh dang gon cho Reviewer: chi Remote duoc nhac trong source
function DA.shapesForSource(source,shapes)
    local res={}
    if type(source)~="string" or not shapes then return res end
    for _,sh in pairs(shapes) do
        if sh.name and #res<8 and source:find(sh.name,1,true) then
            local pos={}
            for i,p in pairs(sh.positions) do
                local ty={}
                for t in pairs(p.types) do ty[#ty+1]=t end
                table.sort(ty)
                pos[tostring(i)]={types=ty,min=p.min,max=p.max,enum=p.values}
            end
            res[sh.name]={argc={sh.argcMin,sh.argcMax},calls=sh.calls,positions=pos}
        end
    end
    return res
end

-- ---------- tuong quan + nen + mau thuan ----------
function DA.correlate(calls,ST,scans,ledgerPairs,sessionsSeenOf)
    local validCalls=0
    local groups={}        -- g -> {remote,args,n,keys={k=>{hits,sum,numN}},records={...}}
    local keyGroups={}     -- k -> set(group) de do do lan toa (nen)
    local keyCalls={}      -- k -> so lan goi hop le co k thay doi
    for _,c in ipairs(calls) do
        if valid(c) then
            validCalls=validCalls+1
            local g=tostring(c.remote).."|"..argGroupOf(c)
            local gr=groups[g]
            if not gr then gr={remote=tostring(c.remote),args=argGroupOf(c),n=0,keys={},records={}};groups[g]=gr end
            gr.n=gr.n+1
            local diffKeys={}
            for k,d in pairs(c.stateDiff or {}) do
                diffKeys[k]=true
                local ks=gr.keys[k]
                if not ks then ks={hits=0,sum=0,numN=0};gr.keys[k]=ks end
                ks.hits=ks.hits+1
                if type(d)=="table" and type(d.before)=="number" and type(d.after)=="number" then ks.sum=ks.sum+(d.after-d.before);ks.numN=ks.numN+1 end
                keyCalls[k]=(keyCalls[k] or 0)+1
                keyGroups[k]=keyGroups[k] or {}
                keyGroups[k][g]=true
            end
            if #gr.records<60 then gr.records[#gr.records+1]={diff=diffKeys,pre=c.preState or {}} end
        end
    end
    -- nen: key doi trong >=50% so lan goi o >=3 nhom khac nhau, hoac ST danh dau nhieu lan "noisy"
    local ambient={}
    for k,cnt in pairs(keyCalls) do
        local spread=count(keyGroups[k])
        local stk=ST and ST.keys and ST.keys[k]
        if (validCalls>=6 and cnt/validCalls>=0.5 and spread>=3) or (stk and (stk.noisyTicks or 0)>=3) then ambient[k]=true end
    end
    local corr,contra={}, {}
    for g,gr in pairs(groups) do
        for k,ks in pairs(gr.keys) do
            local rate=ks.hits/gr.n
            local misses=gr.n-ks.hits
            local contradicted=false
            -- mau thuan: cung nhom goi, key doi khi co khi khong
            if gr.n>=4 and ks.hits>=1 and misses>=1 and rate>=0.15 and rate<=0.85 and not ambient[k] then
                contradicted=true
                local cand={}
                local pks={}
                for _,r in ipairs(gr.records) do for pk,pv in pairs(r.pre) do if type(pv)=="number" then pks[pk]=true end end end
                for pk in pairs(pks) do
                    local hMin,hMax,mMin,mMax,hN,mN=1e300,-1e300,1e300,-1e300,0,0
                    for _,r in ipairs(gr.records) do
                        local v=r.pre[pk]
                        if type(v)=="number" then
                            if r.diff[k] then hN=hN+1;hMin=math.min(hMin,v);hMax=math.max(hMax,v)
                            else mN=mN+1;mMin=math.min(mMin,v);mMax=math.max(mMax,v) end
                        end
                    end
                    if hN>=2 and mN>=2 then
                        if mMax<hMin then cand[#cand+1]={preKey=pk,rule=pk..">="..tostring(hMin),gap=hMin-mMax,hit={hMin,hMax},miss={mMin,mMax}}
                        elseif hMax<mMin then cand[#cand+1]={preKey=pk,rule=pk.."<="..tostring(hMax),gap=mMin-hMax,hit={hMin,hMax},miss={mMin,mMax}} end
                    end
                end
                table.sort(cand,function(a,b) if a.gap~=b.gap then return a.gap>b.gap end return a.preKey<b.preKey end)
                contra[#contra+1]={remote=gr.remote,args=gr.args,key=k,calls=gr.n,hits=ks.hits,misses=misses,
                    hiddenCondition=cand[1] and {candidates={cand[1],cand[2]},status="HYPOTHESIS",note="Nguong tach hit/miss tren preState; can them mau de kiem chung."} or nil,
                    note=cand[1] and "Co the ton tai dieu kien an (HYPOTHESIS)." or "Ket qua khong nhat quan; chua tach duoc dieu kien tu preState."}
            end
            local total,hitsAll=gr.n,ks.hits
            local pk=gr.remote.."|"..k
            local led=ledgerPairs and ledgerPairs[pk]
            if led then total=total+led.n;hitsAll=hitsAll+led.hits end
            local sess=sessionsSeenOf and sessionsSeenOf[pk] or 1
            local conf=DA.score(total,hitsAll/math.max(total,1),scans,sess,ambient[k],contradicted)
            corr[#corr+1]={remote=gr.remote,args=gr.args,key=k,calls=gr.n,hits=ks.hits,rate=round2(rate),
                meanDelta=ks.numN>0 and round2(ks.sum/ks.numN) or nil,ambient=ambient[k] or nil,contradicted=contradicted or nil,
                confidence=conf,sessions=sess}
        end
    end
    table.sort(corr,function(a,b)
        if a.confidence.score~=b.confidence.score then return a.confidence.score>b.confidence.score end
        if a.remote~=b.remote then return a.remote<b.remote end
        return a.key<b.key
    end)
    table.sort(contra,function(a,b) if a.remote~=b.remote then return a.remote<b.remote end return a.key<b.key end)
    local top={}
    for i=1,math.min(40,#corr) do top[i]=corr[i] end
    local ambientList={}
    for k in pairs(ambient) do ambientList[#ambientList+1]=k end
    table.sort(ambientList)
    return {validCalls=validCalls,correlations=top,totalCorrelations=#corr,contradictions=contra,ambientKeys=ambientList}
end

-- ---------- diff Scan1 -> Scan2 theo thuoc tinh ----------
local VOLATILE_FIELD={Position=1,CFrame=1,Velocity=1,AssemblyLinearVelocity=1,AssemblyAngularVelocity=1,Orientation=1,Rotation=1,
    AbsolutePosition=1,AbsoluteSize=1,AbsoluteRotation=1,Size=0,CanvasPosition=1,TextBounds=1,ContentSize=1}
local UNLOCK_FIELD={Visible=true,Enabled=true,Active=true,Interactable=true}
function DA.scanDiff(db,calls)
    local agg,volatile,order={}, 0,{}
    local unlocks={}
    local changedObjects=0
    for _,o in pairs(db and db.objects or {}) do
        local rec=o.rec or {}
        local cls=tostring(rec.className or "?")
        local touched=false
        for _,entry in ipairs(o.log or {}) do
            for _,f in ipairs(entry.fields or {}) do
                local fname=tostring(f.field or "?"):gsub("^properties%.",""):gsub("^attributes%.","@")
                if VOLATILE_FIELD[fname]==1 then volatile=volatile+1
                else
                    touched=true
                    local key=cls.."."..fname
                    local a=agg[key]
                    if not a then a={class=cls,field=fname,objects=0,samples={}};agg[key]=a;order[#order+1]=key end
                    a.objects=a.objects+1
                    if #a.samples<2 then a.samples[#a.samples+1]={path=tostring(rec.path or "?"):sub(-80),before=tostring(f.before):sub(1,40),after=tostring(f.after):sub(1,40),scan=entry.scan} end
                    if UNLOCK_FIELD[fname] and f.before==false and f.after==true and #unlocks<25 then
                        unlocks[#unlocks+1]={path=tostring(rec.path or "?"):sub(-90),className=cls,field=fname,scan=entry.scan}
                    end
                end
            end
        end
        if touched then changedObjects=changedObjects+1 end
    end
    table.sort(order,function(a,b) if agg[a].objects~=agg[b].objects then return agg[a].objects>agg[b].objects end return a<b end)
    local top={}
    for i=1,math.min(30,#order) do top[i]=agg[order[i]] end
    -- cac lan goi Remote hop le gan voi tung scanId (tuong quan thoi gian, khong phai nhan qua)
    local between,byScan={}, {}
    for _,c in ipairs(calls) do
        if valid(c) then
            local sid=tostring(c.scanId or "?")
            local s=byScan[sid]
            if not s then s={n=0,remotes={}};byScan[sid]=s;between[#between+1]=sid end
            s.n=s.n+1
            s.remotes[lastSeg(c.remote)]=(s.remotes[lastSeg(c.remote)] or 0)+1
        end
    end
    table.sort(between)
    local attr={}
    for _,sid in ipairs(between) do
        local rl={}
        for r,nn in pairs(byScan[sid].remotes) do rl[#rl+1]={remote=r,calls=nn} end
        table.sort(rl,function(a,b) if a.calls~=b.calls then return a.calls>b.calls end return a.remote<b.remote end)
        local t5={}
        for i=1,math.min(5,#rl) do t5[i]=rl[i] end
        attr[#attr+1]={scanId=sid,validCalls=byScan[sid].n,topRemotes=t5}
    end
    return {changedObjects=changedObjects,volatileChangesIgnored=volatile,aggregates=top,unlockHints=unlocks,callsByScan=attr,
        note="Thay doi thuoc tinh giua cac lan quet kem cac lan goi Remote cung khoang: TUONG QUAN thoi gian, chua chung minh nhan qua."}
end

-- ---------- do phu + yeu cau cu the ----------
function DA.coverage(db,calls,shapes)
    local total,called,uncalled,single=0,0,{}, {}
    for _,e in pairs(db and db.remotes or {}) do
        if e.inventory then
            total=total+1
            if (e.outgoing or 0)>0 then called=called+1
            elseif #uncalled<20 then uncalled[#uncalled+1]=lastSeg(e.path) end
        end
    end
    table.sort(uncalled)
    local variants={}
    for _,c in ipairs(calls) do
        if valid(c) then
            local r=tostring(c.remote)
            variants[r]=variants[r] or {n=0,g={}}
            variants[r].n=variants[r].n+1
            variants[r].g[argGroupOf(c)]=true
        end
    end
    for r,v in pairs(variants) do if v.n>=3 and count(v.g)==1 then single[#single+1]=lastSeg(r) end end
    table.sort(single)
    local reqs={}
    for i,n in ipairs(uncalled) do
        if i>6 then break end
        reqs[#reqs+1]={field="uncalled:"..n,instruction=("Remote '%s' chua duoc goi khi Record: thuc hien hanh dong lien quan roi REC lai."):format(n),minSamples=3,observe={n}}
    end
    for i,n in ipairs(single) do
        if i>6 then break end
        reqs[#reqs+1]={field="onevariant:"..n,instruction=("Remote '%s' chi co 1 bien the tham so: thu thay doi so luong/loai (vd mua 1 va nhieu) de lo dieu kien."):format(n),minSamples=3,observe={n}}
    end
    return {remotesInventory=total,remotesCalled=called,percent=total>0 and math.floor(called/total*1000+0.5)/10 or nil,
        uncalled=uncalled,singleVariant=single,requests=reqs}
end

-- ---------- ledger lien phien + hoi quy ----------
local LEDGER_CAP=12
DA.ledger={sessions={},order={}}
function DA.ledgerRecord(ledger,sid,entry)
    if not ledger.sessions[sid] then ledger.order[#ledger.order+1]=sid end
    ledger.sessions[sid]=entry     -- cung phien: THAY the, khong cong don (khong dem doi)
    while #ledger.order>LEDGER_CAP do
        local old=table.remove(ledger.order,1)
        ledger.sessions[old]=nil
    end
end
function DA.ledgerPairs(ledger,excludeSid)
    local pairsAgg,seen={}, {}
    for _,sid in ipairs(ledger.order) do
        if sid~=excludeSid then
            local s=ledger.sessions[sid]
            for pk,v in pairs(s and s.corr or {}) do
                local a=pairsAgg[pk]
                if not a then a={n=0,hits=0};pairsAgg[pk]=a end
                a.n=a.n+(v.n or 0);a.hits=a.hits+(v.hits or 0)
                seen[pk]=(seen[pk] or 0)+1
            end
        end
    end
    for pk,c in pairs(seen) do seen[pk]=c+1 end   -- +1: phien hien tai
    return pairsAgg,seen
end
local function typeSig(sh)
    local parts={}
    for i=1,16 do
        local p=sh.positions[i]
        if p then
            local ty={}
            for t in pairs(p.types) do ty[#ty+1]=t end
            table.sort(ty)
            parts[#parts+1]=i..":"..table.concat(ty,"/")
        end
    end
    return "argc"..sh.argcMin.."-"..sh.argcMax.." "..table.concat(parts," ")
end
function DA.regression(ledger,sid,placeVersion,curRemotes,curSigs,curKeys)
    local prevSid
    for i=#ledger.order,1,-1 do if ledger.order[i]~=sid then prevSid=ledger.order[i];break end end
    if not prevSid then return {against=nil,note="Chua co phien truoc de so sanh."} end
    local prev=ledger.sessions[prevSid]
    local res={against=prevSid,previousPlaceVersion=prev.placeVersion,currentPlaceVersion=placeVersion,
        sameVersion=(prev.placeVersion==placeVersion),missingRemotes={},newRemotes={},shapeChanges={},vanishedKeys={}}
    for r in pairs(prev.remotes or {}) do if not curRemotes[r] and #res.missingRemotes<20 then res.missingRemotes[#res.missingRemotes+1]=r end end
    for r in pairs(curRemotes) do if not (prev.remotes or {})[r] and #res.newRemotes<20 then res.newRemotes[#res.newRemotes+1]=r end end
    for r,sig in pairs(curSigs) do
        local old=(prev.sigs or {})[r]
        if old and old~=sig and #res.shapeChanges<20 then res.shapeChanges[#res.shapeChanges+1]={remote=r,before=old,after=sig} end
    end
    for k in pairs(prev.keys or {}) do if not curKeys[k] and #res.vanishedKeys<30 then res.vanishedKeys[#res.vanishedKeys+1]=k end end
    table.sort(res.missingRemotes);table.sort(res.newRemotes);table.sort(res.vanishedKeys)
    table.sort(res.shapeChanges,function(a,b) return a.remote<b.remote end)
    res.note=res.sameVersion and "Cung phien ban game: khac biet co the do chua choi du, khong phai regression."
        or "Khac phien ban game: khac biet duoi day la ung vien regression/thay doi cua game (can xac nhan)."
    return res
end

-- ---------- cong thuc & thoi gian hoi: logic phat hien tu quan sat (HYPOTHESIS) ----------
local function linfit(xs,ys)
    local n=#xs
    local sx,sy,sxx,sxy=0,0,0,0
    for i=1,n do sx=sx+xs[i];sy=sy+ys[i];sxx=sxx+xs[i]*xs[i];sxy=sxy+xs[i]*ys[i] end
    local den=n*sxx-sx*sx
    if math.abs(den)<1e-12 then return nil end
    local a=(n*sxy-sx*sy)/den
    local b=(sy-a*sx)/n
    local mean=sy/n
    local sst,ssr=0,0
    for i=1,n do
        sst=sst+(ys[i]-mean)^2
        ssr=ssr+(ys[i]-(a*xs[i]+b))^2
    end
    return a,b,(sst<1e-12) and 1 or (1-ssr/sst)
end
-- ---------- chon mo hinh / chong overfitting / do bat dinh ----------
local TCRIT={12.71,4.30,3.18,2.78,2.57,2.45,2.36,2.31,2.26,2.23,2.20,2.18,2.16,2.14,2.13,2.12,2.11,2.10,2.09,2.09,2.08,2.07,2.07,2.06,2.06,2.06,2.05,2.05,2.04,2.04}
local function tcrit(df) if df<1 then return nil end return TCRIT[df] or 1.96 end
local function solve3(A,b)
    local n=3
    for c=1,n do
        local p=c
        for r=c+1,n do if math.abs(A[r][c])>math.abs(A[p][c]) then p=r end end
        if math.abs(A[p][c])<1e-12 then return nil end
        A[c],A[p]=A[p],A[c];b[c],b[p]=b[p],b[c]
        for r=c+1,n do
            local f=A[r][c]/A[c][c]
            for k=c,n do A[r][k]=A[r][k]-f*A[c][k] end
            b[r]=b[r]-f*b[c]
        end
    end
    local x={}
    for r=n,1,-1 do
        local sum=b[r]
        for k=r+1,n do sum=sum-A[r][k]*x[k] end
        x[r]=sum/A[r][r]
    end
    return x
end
DA.MODEL_ORDER={"const","prop","linear","tier","quad"}   -- tu don gian den phuc tap (uu tien don gian khi sai so tuong duong)
local function levelsOf(xs)
    local lv,order={}, {}
    for i,x in ipairs(xs) do
        local k=string.format("%.9g",x)
        if not lv[k] then lv[k]={sum=0,n=0};order[#order+1]=k end
        lv[k].sum=lv[k].sum+0;lv[k].n=lv[k].n+1
    end
    return lv,#order
end
local function fitModel(name,xs,ys)
    local n=#xs
    if n==0 then return nil end
    if name=="const" then
        local m=0
        for i=1,n do m=m+ys[i] end
        m=m/n
        return {pred=function() return m end,p=1,params={value=m}}
    elseif name=="prop" then
        local sxx,sxy=0,0
        for i=1,n do sxx=sxx+xs[i]*xs[i];sxy=sxy+xs[i]*ys[i] end
        if sxx<1e-12 then return nil end
        local a=sxy/sxx
        return {pred=function(x) return a*x end,p=1,params={slope=a,intercept=0},sxx=sxx}
    elseif name=="linear" then
        local a,b=linfit(xs,ys)
        if not a then return nil end
        local mx=0
        for i=1,n do mx=mx+xs[i] end
        mx=mx/n
        local sxx=0
        for i=1,n do sxx=sxx+(xs[i]-mx)^2 end
        return {pred=function(x) return a*x+b end,p=2,params={slope=a,intercept=b},sxx=sxx}
    elseif name=="quad" then
        local s0,s1,s2,s3,s4,t0,t1,t2=n,0,0,0,0,0,0,0
        for i=1,n do
            local x,y=xs[i],ys[i]
            s1=s1+x;s2=s2+x*x;s3=s3+x^3;s4=s4+x^4
            t0=t0+y;t1=t1+x*y;t2=t2+x*x*y
        end
        local sol=solve3({{s4,s3,s2},{s3,s2,s1},{s2,s1,s0}},{t2,t1,t0})
        if not sol then return nil end
        local a,b,c=sol[1],sol[2],sol[3]
        return {pred=function(x) return a*x*x+b*x+c end,p=3,params={a=a,b=b,c=c}}
    elseif name=="tier" then
        local sum,cnt={}, {}
        for i=1,n do
            local k=string.format("%.9g",xs[i])
            sum[k]=(sum[k] or 0)+ys[i];cnt[k]=(cnt[k] or 0)+1
        end
        local mean,levels={}, 0
        for k,v in pairs(sum) do mean[k]=v/cnt[k];levels=levels+1 end
        if levels<2 then return nil end
        return {pred=function(x) return mean[string.format("%.9g",x)] end,p=levels,params={levels=levels},mean=mean,cnt=cnt}
    end
end
local function rmseOf(fit,xs,ys)
    local ss=0
    for i=1,#xs do
        local p=fit.pred(xs[i])
        if p==nil then return nil end
        ss=ss+(ys[i]-p)^2
    end
    return math.sqrt(ss/#xs)
end
local function looRmse(name,xs,ys)
    local n=#xs
    local ss=0
    for i=1,n do
        local tx,ty={}, {}
        for j=1,n do if j~=i then tx[#tx+1]=xs[j];ty[#ty+1]=ys[j] end end
        local f=fitModel(name,tx,ty)
        if not f then return nil end
        local p=f.pred(xs[i])
        if p==nil then return nil end   -- vd: muc (tier) chi co 1 mau: khong the du doan khi bo mau do
        ss=ss+(ys[i]-p)^2
    end
    return math.sqrt(ss/n)
end
-- chon mo hinh bang kiem cheo bo-1 (LOO). minN/minD: nguong mau/gia tri x khac nhau cho mo hinh tuyen tinh.
-- tra ve sel={model,fit,trainRmse,loo,compared={...},uncertainty={...}} hoac nil,rejected(list)
function DA.selectModel(xs,ys,minN,minD)
    local n=#xs
    local lv,d=levelsOf(xs)
    local need={const=2,prop=minN,linear=minN,tier=8,quad=math.max(minN,10)}
    local needD={const=1,prop=minD,linear=minD,tier=2,quad=5}
    local rejected,elig={}, {}
    for _,name in ipairs(DA.MODEL_ORDER) do
        local ok,why=true,nil
        if n<need[name] then ok=false;why="too_few_samples" 
        elseif d<needD[name] then ok=false;why="too_few_distinct_x" end
        if ok and name=="tier" and d>math.floor(n/3) then ok=false;why="too_many_levels_for_samples" end
        if ok then
            local f=fitModel(name,xs,ys)
            if f then
                local tr=rmseOf(f,xs,ys)
                local loo=looRmse(name,xs,ys)
                if tr and loo then
                    -- dau hieu overfit: sai so huan luyen nho nhung sai so kiem cheo lon hon nhieu
                    if loo>3*tr+1e-9 and name~="const" and loo>0.25*(looRmse("const",xs,ys) or 0) then
                        rejected[#rejected+1]={model=name,reason="overfit_loo",train=tr,loo=loo}
                    else elig[#elig+1]={model=name,fit=f,train=tr,loo=loo} end
                end
            end
        elseif name~="const" and n>=3 then
            -- mo hinh phuc tap khop dep tren it mau => chinh la tinh huong dang nghi ngo
            local f=fitModel(name,xs,ys)
            local cf=fitModel("const",xs,ys)
            if f and cf then
                local tr,cr=rmseOf(f,xs,ys),rmseOf(cf,xs,ys)
                if tr and cr and cr>1e-9 and tr<=0.02*cr then rejected[#rejected+1]={model=name,reason=why,n=n,need=need[name],distinctX=d,needDistinctX=needD[name]} end
            end
        end
    end
    local constE
    local best=1e300
    for _,e in ipairs(elig) do
        if e.model=="const" then constE=e end
        if e.loo<best then best=e.loo end
    end
    if not constE then return nil,rejected end
    local chosen
    for _,e in ipairs(elig) do
        if e.loo<=best*1.1+1e-9 then chosen=e;break end   -- don gian nhat trong nhom ngang sai so
    end
    local compared={}
    for _,e in ipairs(elig) do compared[#compared+1]={model=e.model,loo=round2(e.loo),train=round2(e.train),params=e.fit.p} end
    if not chosen or chosen.model=="const" then
        if constE.train<=1e-9 then return {model="const",fit=constE.fit,train=constE.train,loo=constE.loo,compared=compared},rejected end
        return nil,rejected
    end
    if chosen.loo>0.5*constE.loo+1e-12 then
        rejected[#rejected+1]={model=chosen.model,reason="no_better_than_constant",loo=chosen.loo,constLoo=constE.loo}
        return nil,rejected
    end
    -- do bat dinh: sai so chuan, khoang tin cay 95% cho he so goc (mo hinh 1 bien), muc day du cua bang chung
    local df=n-chosen.fit.p
    local mn,mx=1e300,-1e300
    for _,x in ipairs(xs) do if x<mn then mn=x end if x>mx then mx=x end end
    local unc={n=n,df=df,rmse=round2(chosen.train),looRmse=round2(chosen.loo),xRange={round2(mn),round2(mx)},distinctX=d}
    local p=chosen.fit.params
    if (chosen.model=="prop" or chosen.model=="linear") and df>=1 and chosen.fit.sxx and chosen.fit.sxx>1e-12 then
        local s=math.sqrt(math.max(0,(chosen.train^2)*n/df))
        local se=s/math.sqrt(chosen.fit.sxx)
        local tc=tcrit(df)
        unc.slopeStdErr=round2(se)
        if tc then
            unc.slopeCI={round2(p.slope-tc*se),round2(p.slope+tc*se)}
            unc.relWidth=(math.abs(p.slope)>1e-12) and round2(2*tc*se/math.abs(p.slope)) or nil
        end
    end
    local limited=(df<3) or (unc.relWidth~=nil and unc.relWidth>0.2) or d<4
    unc.completeness=limited and "limited" or "adequate"
    unc.validity="Chỉ hợp lệ trong khoảng x quan sát ["..tostring(unc.xRange[1])..","..tostring(unc.xRange[2]).."]; ngoài khoảng là ngoại suy."
    return {model=chosen.model,fit=chosen.fit,train=chosen.train,loo=chosen.loo,compared=compared,uncertainty=unc},rejected
end

-- moi (remote,khoa state so): delta la hang so, hoac mo hinh chon boi LOO theo mot tham so / mot khoa preState
function DA.formulas(calls,ambient)
    ambient=ambient or {}
    local byRemote={}
    for _,c in ipairs(calls) do
        if valid(c) and type(c.stateDiff)=="table" then
            local key=tostring(c.remote)
            local gr=byRemote[key]
            if not gr then gr={};byRemote[key]=gr end
            local x={}
            if c.args and type(c.args.values)=="table" then
                for i=1,math.min(tonumber(c.args.argc) or 0,4) do
                    local v=c.args.values[tostring(i)]
                    if type(v)=="number" then x[i]=v end
                end
            end
            gr[#gr+1]={x=x,pre=c.preState or {},diff=c.stateDiff}
        end
    end
    local out,rejectedAll={}, {}
    for remote,list in pairs(byRemote) do
        local keys={}
        for _,s in ipairs(list) do
            for k,d in pairs(s.diff) do
                if not ambient[k] and type(d)=="table" and type(d.before)=="number" and type(d.after)=="number" then keys[k]=true end
            end
        end
        for k in pairs(keys) do
            local rows={}
            for _,s in ipairs(list) do
                local d=s.diff[k]
                if type(d)=="table" and type(d.before)=="number" and type(d.after)=="number" then rows[#rows+1]={x=s.x,pre=s.pre,delta=d.after-d.before} end
            end
            if #rows>=4 then
                local best
                local same=true
                for i=2,#rows do if math.abs(rows[i].delta-rows[1].delta)>1e-9 then same=false;break end end
                if same then
                    best={kind="constant",model="const",value=round2(rows[1].delta),n=#rows,uncertainty={n=#rows,rmse=0,completeness=(#rows>=8) and "adequate" or "limited"}}
                else
                    local function try(kind,label,getx,minN,minDistinct)
                        local xs,ys={}, {}
                        for _,r in ipairs(rows) do
                            local x=getx(r)
                            if type(x)=="number" then xs[#xs+1]=x;ys[#ys+1]=r.delta end
                        end
                        if #xs>=4 then
                            local sel,rej=DA.selectModel(xs,ys,minN,minDistinct)
                            for _,rj in ipairs(rej) do
                                if #rejectedAll<20 then rejectedAll[#rejectedAll+1]={remote=remote,key=k,from=label,model=rj.model,reason=rj.reason,n=rj.n or #xs,need=rj.need} end
                            end
                            if sel and sel.model~="const" and (not best or sel.loo<best.loo) then
                                local p=sel.fit.params
                                best={kind=(sel.model=="quad" and "quadratic_" or sel.model=="tier" and "tiered_" or "linear_")..(kind=="arg" and "arg" or "state"),
                                    model=sel.model=="prop" and "proportional" or (sel.model=="quad" and "quadratic" or sel.model),
                                    from=label,loo=sel.loo,n=#xs,compared=sel.compared,uncertainty=sel.uncertainty}
                                if p.slope then best.slope=round2(p.slope);best.intercept=round2(p.intercept) end
                                if sel.model=="quad" then best.coef={a=round2(p.a),b=round2(p.b),c=round2(p.c)} end
                                if sel.model=="tier" then
                                    local lv={}
                                    for lk,m in pairs(sel.fit.mean) do lv[#lv+1]={x=tonumber(lk),delta=round2(m),n=sel.fit.cnt[lk]} end
                                    table.sort(lv,function(a,b) return a.x<b.x end)
                                    best.levels=lv
                                end
                                if best.uncertainty and best.uncertainty.slopeCI and best.slope then
                                    -- R2 giu lai de tuong thich: 1 - train^2/var(y)
                                    local my=0 for _,v in ipairs(ys) do my=my+v end my=my/#ys
                                    local sst=0 for _,v in ipairs(ys) do sst=sst+(v-my)^2 end
                                    best.r2=sst>1e-12 and round2(1-(#ys)*(sel.train^2)/sst) or 1
                                end
                            end
                        end
                    end
                    for i=1,4 do try("arg","arg"..i,function(r) return r.x[i] end,5,3) end
                    local pks={}
                    for _,r in ipairs(rows) do for pk,pv in pairs(r.pre) do if type(pv)=="number" and pk~=k and not ambient[pk] then pks[pk]=true end end end
                    for pk in pairs(pks) do try("state","state:"..pk,function(r) return r.pre[pk] end,6,4) end
                end
                if best then
                    best.remote=remote;best.key=k;best.samples=#rows
                    local u=best.uncertainty or {}
                    best.grade=(#rows>=8 and u.completeness~="limited") and "B" or "C";best.status="HYPOTHESIS"
                    out[#out+1]=best
                end
            end
        end
    end
    table.sort(out,function(a,b) if a.remote~=b.remote then return a.remote<b.remote end return a.key<b.key end)
    table.sort(rejectedAll,function(a,b) if a.remote~=b.remote then return a.remote<b.remote end if a.key~=b.key then return a.key<b.key end return a.model<b.model end)
    return out,rejectedAll
end
-- thoi gian hoi: khoang cach tu lan THANH CONG truoc: lan that bai luon ngan hon lan thanh cong => nguong toi thieu
function DA.cooldowns(calls,ambient)
    ambient=ambient or {}
    local groups={}
    for _,c in ipairs(calls) do
        if valid(c) and type(c.clock)=="number" then
            local g=tostring(c.remote).."|"..argGroupOf(c)
            local gr=groups[g]
            if not gr then gr={remote=tostring(c.remote),args=argGroupOf(c),list={}};groups[g]=gr end
            local hit=false
            for k in pairs(c.stateDiff or {}) do if not ambient[k] then hit=true;break end end
            gr.list[#gr.list+1]={t=c.clock,hit=hit}
        end
    end
    local out={}
    for _,gr in pairs(groups) do
        table.sort(gr.list,function(a,b) return a.t<b.t end)
        if #gr.list>=6 then
            local lastHit
            local hitI,missI={}, {}
            for _,e in ipairs(gr.list) do
                if lastHit then
                    local d=e.t-lastHit
                    if e.hit then hitI[#hitI+1]=d else missI[#missI+1]=d end
                end
                if e.hit then lastHit=e.t end
            end
            if #hitI>=2 and #missI>=2 then
                local minHit,maxMiss=1e300,-1e300
                for _,d in ipairs(hitI) do if d<minHit then minHit=d end end
                for _,d in ipairs(missI) do if d>maxMiss then maxMiss=d end end
                if maxMiss<minHit then
                    local width=minHit-maxMiss
                    out[#out+1]={remote=gr.remote,args=gr.args,afterSeconds=round2(minHit),lowerBound=round2(maxMiss),hits=#hitI,misses=#missI,status="HYPOTHESIS",
                        uncertainty={width=round2(width),relWidth=minHit>0 and round2(width/minHit) or nil,completeness=(#hitI>=3 and #missI>=3 and width<=minHit*0.5) and "adequate" or "limited"},
                        note="Lan goi khi chua du thoi gian tu lan thanh cong truoc thi khong doi state; nguong nam trong (lowerBound, afterSeconds]."}
                end
            end
        end
    end
    table.sort(out,function(a,b) if a.remote~=b.remote then return a.remote<b.remote end return a.args<b.args end)
    return out
end

-- ---------- diem vao ----------
function DA.analyze(opts)
    local db,calls,ST=opts.db,opts.calls or {},opts.ST
    local sid=tostring(opts.sessionId or "?")
    local scans=db and db.scans and #db.scans or 0
    local ledger=opts.ledger or DA.ledger
    local lp,sessSeen=DA.ledgerPairs(ledger,sid)
    local shapes=DA.argShapes(calls)
    local cor=DA.correlate(calls,ST,scans,lp,sessSeen)
    local out={schema="RUM_DEEP_V1",version=DA.VERSION,builtAtUtc=U.utc(),
        basis={calls=#calls,validCalls=cor.validCalls,scans=scans,sessionsInLedger=#ledger.order},
        correlations=cor.correlations,totalCorrelations=cor.totalCorrelations,contradictions=cor.contradictions,ambientKeys=cor.ambientKeys,
        argShapes=shapes,scanDiff=DA.scanDiff(db,calls),coverage=DA.coverage(db,calls,shapes)}
    out.requests=out.coverage.requests
    local ambientSet={}
    for _,k in ipairs(cor.ambientKeys) do ambientSet[k]=true end
    out.formulas,out.formulaRejected=DA.formulas(calls,ambientSet)
    if #out.formulaRejected>10 then for i=#out.formulaRejected,11,-1 do out.formulaRejected[i]=nil end end
    out.cooldowns=DA.cooldowns(calls,ambientSet)
    for _,c in ipairs(out.contradictions) do
        for _,cd in ipairs(out.cooldowns) do
            if cd.remote==c.remote and cd.args==c.args then c.timeCondition=cd;c.note="Giả thuyết: mâu thuẫn do thời gian hồi (xem timeCondition)." end
        end
    end
    -- ledger: ghi phien hien tai (thay the neu da co), roi so sanh voi phien truoc
    local corrNow,remotes,sigs,keys={}, {}, {}, {}
    for _,c in ipairs(cor.correlations) do
        local pk=c.remote.."|"..c.key
        local a=corrNow[pk]
        if not a then a={n=0,hits=0};corrNow[pk]=a end
        a.n=a.n+c.calls;a.hits=a.hits+c.hits
    end
    for r,sh in pairs(shapes) do remotes[lastSeg(r)]=true;sigs[lastSeg(r)]=typeSig(sh) end
    local kn=0
    for k in pairs(ST and ST.keys or {}) do kn=kn+1;if kn<=200 then keys[k]=true end end
    out.regression=DA.regression(ledger,sid,opts.placeVersion,remotes,sigs,keys)
    DA.ledgerRecord(ledger,sid,{at=U.utc(),placeVersion=opts.placeVersion,corr=corrNow,remotes=remotes,sigs=sigs,keys=keys,calls=#calls})
    out.crossSession={sessions=#ledger.order,placeVersions=(function() local s,l={}, {} for _,id in ipairs(ledger.order) do local pv=tostring(ledger.sessions[id].placeVersion);if not s[pv] then s[pv]=true;l[#l+1]=pv end end return l end)(),
        strengthened=(function() local l={} for pk,n in pairs(sessSeen) do if n>=2 and #l<15 then l[#l+1]={pair=pk,sessions=n} end end table.sort(l,function(a,b) return a.pair<b.pair end) return l end)()}
    DA.last=out
    return out
end

-- tom tat gon cho Analyst (khong gui du lieu tho)
function DA.compact(d)
    if type(d)~="table" then return nil end
    local c={}
    for i,x in ipairs(d.correlations or {}) do
        if i>12 then break end
        c[i]={remote=lastSeg(x.remote),args=x.args,key=x.key,calls=x.calls,hits=x.hits,grade=x.confidence.grade,score=x.confidence.score,ambient=x.ambient,contradicted=x.contradicted}
    end
    local ct={}
    for i,x in ipairs(d.contradictions or {}) do
        if i>6 then break end
        ct[i]={remote=lastSeg(x.remote),key=x.key,hits=x.hits,misses=x.misses,rule=x.hiddenCondition and x.hiddenCondition.candidates[1] and x.hiddenCondition.candidates[1].rule or nil}
    end
    local cov=d.coverage or {}
    return {basis=d.basis,topCorrelations=c,contradictions=ct,ambientKeys=d.ambientKeys,
        coverage={percent=cov.percent,uncalled=cov.uncalled,singleVariant=cov.singleVariant},
        logic={formulas=(function() local l={} for i,f in ipairs(d.formulas or {}) do if i>6 then break end l[i]={remote=lastSeg(f.remote),key=f.key,kind=f.kind,model=f.model,from=f.from,slope=f.slope,intercept=f.intercept,value=f.value,coef=f.coef,levels=f.levels,r2=f.r2,grade=f.grade,ci=f.uncertainty and f.uncertainty.slopeCI,completeness=f.uncertainty and f.uncertainty.completeness} end return l end)(),
            cooldowns=(function() local l={} for i,f in ipairs(d.cooldowns or {}) do if i>6 then break end l[i]={remote=lastSeg(f.remote),afterSeconds=f.afterSeconds,lowerBound=f.lowerBound,completeness=f.uncertainty and f.uncertainty.completeness} end return l end)(),
            rejected=(function() local l={} for i,f in ipairs(d.formulaRejected or {}) do if i>4 then break end l[i]={remote=lastSeg(f.remote),key=f.key,model=f.model,reason=f.reason,n=f.n,need=f.need} end return l end)()},
        scanDiffTop=(function() local l={} for i,a in ipairs(d.scanDiff and d.scanDiff.aggregates or {}) do if i>8 then break end l[i]={field=a.class.."."..a.field,objects=a.objects} end return l end)(),
        regression=d.regression and {against=d.regression.against,sameVersion=d.regression.sameVersion,missingRemotes=d.regression.missingRemotes,shapeChanges=d.regression.shapeChanges and #d.regression.shapeChanges or 0},
        note="Tuong quan quan sat phia client, khong phai chung minh logic server."}
end
-- do tin cay cho muc catalog: lay diem cao nhat cua cac Remote lien quan
function DA.entryConfidence(entry,deep)
    if type(entry)~="table" or type(deep)~="table" then return nil end
    local names={}
    for _,r in ipairs(entry.remotes or {}) do
        local p=type(r)=="table" and r.path or r
        if type(p)=="string" then names[lastSeg(p)]=true end
    end
    local best
    for _,c in ipairs(deep.correlations or {}) do
        if names[lastSeg(c.remote)] and (not best or c.confidence.score>best.score) then best=c.confidence end
    end
    return best and {score=best.score,grade=best.grade} or nil
end

-- state provider: ledger lien phien duoc luu chung file RUM_STATE
RUM.State.register("deep",{version=1,
    save=function() return DA.ledger end,
    load=function(d) if type(d.sessions)=="table" and type(d.order)=="table" then DA.ledger=d end end})

-- ---------- kiem thu hoi quy voi du lieu co dinh ----------
RUM.Tests.add("deep.chon mo hinh: bac hai va bac thang thang mo hinh tuyen tinh khi du lieu dung",function()
    local xs,ys={}, {}
    for x=1,10 do xs[#xs+1]=x;ys[#ys+1]=x*x end
    local sel=DA.selectModel(xs,ys,5,3)
    if not sel or sel.model~="quad" then return false,"quad: "..tostring(sel and sel.model) end
    local tx,ty={}, {}
    for _,lv in ipairs({{1,5},{2,10},{3,20}}) do for _=1,4 do tx[#tx+1]=lv[1];ty[#ty+1]=lv[2] end end
    local s2=DA.selectModel(tx,ty,5,3)
    return (s2 and s2.model=="tier") or false,"tier: "..tostring(s2 and s2.model)
end)
RUM.Tests.add("deep.chong overfit: khop dep tren it mau bi tu choi va ghi ly do; nhieu khong bi quad hoa",function()
    local sel,rej=DA.selectModel({1,2,3,4},{-10,-20,-30,-40},5,3)
    if sel then return false,"4 mau van ra cong thuc" end
    local found=false
    for _,r in ipairs(rej) do if r.reason=="too_few_samples" and (r.model=="linear" or r.model=="prop") then found=true end end
    if not found then return false,"thieu ly do too_few_samples" end
    local xs,ys={}, {}
    for x=1,12 do xs[#xs+1]=x;ys[#ys+1]=2*x+((x%2==0) and 0.3 or -0.3) end
    local s2=DA.selectModel(xs,ys,5,3)
    return (s2 and (s2.model=="prop" or s2.model=="linear")) or false,"mo hinh: "..tostring(s2 and s2.model)
end)
RUM.Tests.add("deep.do bat dinh: khoang tin cay 95% chua he so that; trang thai day du",function()
    local xs,ys={}, {}
    for x=1,12 do xs[#xs+1]=x;ys[#ys+1]=2*x+((x%2==0) and 0.3 or -0.3) end
    local sel=DA.selectModel(xs,ys,5,3)
    local u=sel and sel.uncertainty
    if not (u and u.slopeCI and u.slopeCI[1]<=2 and u.slopeCI[2]>=2) then return false,"CI khong chua 2" end
    if u.completeness~="adequate" or not u.validity then return false,"completeness" end
    local calls={}
    for q=1,6 do
        calls[#calls+1]={remote="G.Buy",observed=true,callIndex=q,clock=q,args={argc=1,values={["1"]=q}},stateDiff={Coins={before=100,after=100-10*q+((q%2==0) and 0.2 or -0.2)}},preState={}}
    end
    local f=DA.formulas(calls,{})
    return (f[1] and f[1].uncertainty and f[1].uncertainty.slopeCI and f[1].model) and true or false,"formulas khong mang uncertainty"
end)

RUM.Tests.add("deep.cong thuc: delta=-10*so luong (tuyen tinh theo tham so) va hang so",function()
    local calls={}
    for q=1,6 do
        calls[#calls+1]={remote="G.Buy",method="FireServer",argsText="\"Sword\", "..q,observed=true,callIndex=q,clock=q,
            args={argc=2,values={["1"]="Sword",["2"]=q}},stateDiff={Coins={before=100,after=100-10*q},Reward={before=0,after=5}},preState={Level=3}}
    end
    local f=DA.formulas(calls,{})
    local lin,const
    for _,x in ipairs(f) do if x.key=="Coins" then lin=x elseif x.key=="Reward" then const=x end end
    if not lin or lin.kind~="linear_arg" or lin.from~="arg2" or math.abs(lin.slope+10)>1e-6 or math.abs(lin.intercept)>1e-6 then return false,"tuyen tinh" end
    return (const and const.kind=="constant" and const.value==5) or false,"hang so"
end)
RUM.Tests.add("deep.cong thuc: khong bao cong thuc khi du lieu nhieu / it mau",function()
    local calls={}
    local d={7,-3,12,0,9}
    for i,v in ipairs(d) do
        calls[#calls+1]={remote="G.Roll",method="FireServer",argsText=tostring(i),observed=true,callIndex=i,clock=i,
            args={argc=1,values={["1"]=i}},stateDiff={Gold={before=0,after=v}},preState={}}
    end
    if #DA.formulas(calls,{})~=0 then return false,"bao cong thuc gia" end
    local few={calls[1],calls[2]}
    return #DA.formulas(few,{})==0 or false,"it mau"
end)
RUM.Tests.add("deep.thoi gian hoi: nguong tach lan that bai/thanh cong",function()
    local calls={}
    local times={0,1,2,5,6,7,10,11,12,15}
    local hits={[0]=true,[5]=true,[10]=true,[15]=true}
    for i,t in ipairs(times) do
        calls[#calls+1]={remote="G.Claim",method="FireServer",argsText="",observed=true,callIndex=i,clock=t,args={argc=0,values={}},
            stateDiff=hits[t] and {Coins={before=0,after=1}} or {},preState={}}
    end
    local cd=DA.cooldowns(calls,{})
    return (#cd==1 and cd[1].afterSeconds==5 and cd[1].lowerBound==2) or false,"cooldown"
end)
local function mk(remote,method,argsText,diff,pre,vals)
    local values={}
    for i,v in ipairs(vals or {}) do values[tostring(i)]=v end
    return {remote=remote,method=method or "FireServer",argsText=argsText or "",observed=true,stateDiff=diff or {},preState=pre or {},
        args={argc=#(vals or {}),values=values},scanId="s1"}
end
RUM.Tests.add("deep.tuong quan: Remote->key co diem cao, key 'nen' bi loai tru",function()
    local calls={}
    for i=1,6 do calls[#calls+1]=mk("RS.Buy","FireServer","1",{Coins={before=100,after=50},Tick={before=i,after=i+1}},{},{1}) end
    for i=1,6 do calls[#calls+1]=mk("RS.Sell","FireServer","2",{Tick={before=i,after=i+1}},{},{2}) end
    for i=1,6 do calls[#calls+1]=mk("RS.Open","FireServer","3",{Tick={before=i,after=i+1}},{},{3}) end
    local r=DA.correlate(calls,nil,2,nil,nil)
    local buyCoins,tickAmbient
    for _,c in ipairs(r.correlations) do if c.remote=="RS.Buy" and c.key=="Coins" then buyCoins=c end end
    for _,k in ipairs(r.ambientKeys) do if k=="Tick" then tickAmbient=true end end
    if not buyCoins then return false,"khong thay tuong quan Buy->Coins" end
    if not tickAmbient then return false,"khong nhan ra Tick la nen" end
    return (buyCoins.confidence.grade~="C" and buyCoins.hits==6) or false,"diem="..tostring(buyCoins.confidence.score)
end)
RUM.Tests.add("deep.mau thuan: tach nguong dieu kien an tu preState",function()
    local calls={}
    for lv=5,7 do calls[#calls+1]=mk("RS.Up","FireServer","#",{Power={before=1,after=2}},{Level=lv},{1}) end
    for lv=1,3 do calls[#calls+1]=mk("RS.Up","FireServer","#",{},{Level=lv},{1}) end
    local r=DA.correlate(calls,nil,2,nil,nil)
    local c=r.contradictions[1]
    if not c then return false,"khong phat hien mau thuan" end
    local cand=c.hiddenCondition and c.hiddenCondition.candidates[1]
    return (cand and cand.preKey=="Level" and cand.rule=="Level>=5") or false,tostring(cand and cand.rule)
end)
RUM.Tests.add("deep.hinh dang tham so + doi chieu ma (kieu, so luong, khoang)",function()
    local calls={}
    for i=1,6 do calls[#calls+1]=mk("RS.Buy","FireServer","#",{},{},{i,"gold"}) end
    local shapes=DA.argShapes(calls)
    local f1=DA.checkCode('local r=game.ReplicatedStorage.Buy\nr:FireServer("x","gold")\n',shapes)
    local f2=DA.checkCode('game.ReplicatedStorage.Buy:FireServer(3)\n',shapes)
    local f3=DA.checkCode('game.ReplicatedStorage.Buy:FireServer(3,"gold")\n',shapes)
    local f4=DA.checkCode('game.ReplicatedStorage.Unknown:FireServer(1)\n',shapes)
    return (#f1>=1 and #f2>=1 and #f3==0 and #f4==1) or false,("f1=%d f2=%d f3=%d f4=%d"):format(#f1,#f2,#f3,#f4)
end)
RUM.Tests.add("deep.ledger: cung phien ghi 2 lan khong cong don; hoi quy phat hien remote mat/doi chu ky",function()
    local L={sessions={},order={}}
    DA.ledgerRecord(L,"A",{placeVersion=1,corr={["R|k"]={n=5,hits=5}},remotes={Buy=true,Old=true},sigs={Buy="argc1-1 1:number"},keys={Coins=true,Gone=true}})
    DA.ledgerRecord(L,"A",{placeVersion=1,corr={["R|k"]={n=5,hits=5}},remotes={Buy=true,Old=true},sigs={Buy="argc1-1 1:number"},keys={Coins=true,Gone=true}})
    if #L.order~=1 then return false,"nhan doi phien" end
    local lp=DA.ledgerPairs(L,"B")
    if lp["R|k"].n~=5 then return false,"cong don sai" end
    local reg=DA.regression(L,"B",2,{Buy=true,New=true},{Buy="argc1-1 1:string"},{Coins=true})
    return (reg.missingRemotes[1]=="Old" and reg.newRemotes[1]=="New" and #reg.shapeChanges==1 and reg.vanishedKeys[1]=="Gone" and not reg.sameVersion) or false,"regression"
end)
RUM.Tests.add("deep.diem tin cay: lap nhieu + nhat quan > lap it; nen/mau thuan bi tru",function()
    local hi=DA.score(8,1,3,1,false,false).score
    local lo=DA.score(1,1,1,1,false,false).score
    local amb=DA.score(8,1,3,1,true,false).score
    local con=DA.score(8,1,3,1,false,true).score
    return (hi>lo and hi>amb and hi>con) or false,("hi=%d lo=%d amb=%d con=%d"):format(hi,lo,amb,con)
end)
return DA
end)()




