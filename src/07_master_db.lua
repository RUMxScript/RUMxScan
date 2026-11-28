-- =====================================================================
-- V8.8 MASTER DATABASE: hop nhat moi lan quet vao MOT bo du lieu tong hop.
-- Chong trung: moi scanId chi duoc hop nhat 1 lan (idempotent); doi tuong dinh danh theo path|class#n;
-- script theo path|class + fingerprint; raw call theo scanId|index. Khong goi API Roblox.
-- Gioi han trung thuc: van phai liet ke Instance moi lan quet (chi tiet kiem la luu tru/xuat file, khong phai chi phi quet).
-- =====================================================================
local MDB=(function()
local M={}
local OBJ_LOG_CAP,RAW_CAP,RAWIN_CAP,SERIES_SEG_CAP=6,8000,6000,10
local function deepEq(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not deepEq(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function addDiffs(prefix,a,b,out,cap)
    if #out>=cap then return end
    if type(a)~="table" then a={} end
    if type(b)~="table" then b={} end
    for k,v in pairs(b) do
        if not deepEq(a[k],v) then
            out[#out+1]={field=prefix.."."..tostring(k),before=a[k]==nil and "<absent>" or a[k],after=v}
            if #out>=cap then return end
        end
    end
    for k,v in pairs(a) do
        if b[k]==nil then
            out[#out+1]={field=prefix.."."..tostring(k),before=v,after="<absent>"}
            if #out>=cap then return end
        end
    end
end
local function sumInto(dst,src)
    for k,v in pairs(src or {}) do
        if type(v)=="number" then dst[k]=(dst[k] or 0)+v end
    end
end
local utc=RUM.Util.utc

function M.new(sessionId)
    return {schema="RUM_MASTER_DB_V1",sessionId=sessionId,createdAtUtc=utc(),
        scans={},merged={},objects={},order={},remotes={},links={},scripts={},series={},
        rawCalls={},rawIncoming={},rawKeys={},
        counters={objectsNew=0,objectsReused=0,objectsChanged=0,scriptsNew=0,scriptsUnchanged=0,scriptsUpdated=0,
            rawAdded=0,rawDuplicatesSkipped=0,rawDropped=0,rawIncomingDropped=0,duplicateMergesRefused=0},
        sourceRemaining=0,sourceKnownOk=0,sourceClientScripts=0}
end

local function mergeObjects(db,snap,yield)
    local counter,seen,dupPaths={}, {},0
    local rep={total=0,new=0,unchanged=0,changed=0,returned=0,notObserved=0,stillAbsent=0,duplicatePaths=0}
    for i,r in ipairs(snap.records or {}) do
        rep.total=rep.total+1
        local base=tostring(r.path).."|"..tostring(r.className)
        local n=(counter[base] or 0)+1
        counter[base]=n
        if n==2 then dupPaths=dupPaths+1 end
        local key=base.."#"..n
        local o=db.objects[key]
        if not o then
            o={key=key,first=snap.sequence,last=snap.sequence,seen=1,appearances=1,disappearances=0,present=true,changes=0,log={},rec=r}
            db.objects[key]=o
            db.order[#db.order+1]=key
            rep.new=rep.new+1
            db.counters.objectsNew=db.counters.objectsNew+1
        else
            if not o.present then o.appearances=o.appearances+1;rep.returned=rep.returned+1 end
            local diffs={}
            addDiffs("properties",o.rec.properties,r.properties,diffs,6)
            addDiffs("attributes",o.rec.attributes,r.attributes,diffs,6)
            if not deepEq(o.rec.tags,r.tags) then diffs[#diffs+1]={field="tags",before=o.rec.tags or "<absent>",after=r.tags or "<absent>"} end
            if #diffs>0 then
                o.changes=o.changes+1
                rep.changed=rep.changed+1
                db.counters.objectsChanged=db.counters.objectsChanged+1
                o.log[#o.log+1]={scan=snap.sequence,fields=diffs}
                if #o.log>OBJ_LOG_CAP then table.remove(o.log,1) end
            else
                rep.unchanged=rep.unchanged+1
                db.counters.objectsReused=db.counters.objectsReused+1
            end
            o.rec=r;o.last=snap.sequence;o.seen=o.seen+1;o.present=true;o.lastAbsentScan=o.lastAbsentScan
        end
        seen[key]=true
        if yield and i%2000==0 then yield() end
    end
    for _,key in ipairs(db.order) do
        local o=db.objects[key]
        if not seen[key] then
            if o.present then o.present=false;o.disappearances=o.disappearances+1;o.lastAbsentScan=snap.sequence;rep.notObserved=rep.notObserved+1
            else rep.stillAbsent=rep.stillAbsent+1 end
        end
    end
    rep.duplicatePaths=dupPaths
    return rep
end

local function mergePositions(dst,positions)
    for _,p in ipairs(positions or {}) do
        local i=p.position
        local d=dst[i]
        if not d then d={types={},samples=0,distinct={},distinctN=0,longStrings=0};dst[i]=d end
        for _,t in ipairs(p.types or {}) do d.types[t.type]=(d.types[t.type] or 0)+(t.count or 0) end
        d.samples=d.samples+(p.samples or 0)
        if type(p.min)=="number" and (d.min==nil or p.min<d.min) then d.min=p.min end
        if type(p.max)=="number" and (d.max==nil or p.max>d.max) then d.max=p.max end
        if p.distinctOverflow then d.overflow=true end
        for _,v in ipairs(p.distinctValues or {}) do
            if not d.distinct[v] then
                if d.distinctN<12 then d.distinct[v]=true;d.distinctN=d.distinctN+1 else d.overflow=true end
            end
        end
        d.longStrings=d.longStrings+(p.longStrings or 0)
        d.instanceClass=p.instanceClass or d.instanceClass
        d.tableFieldsLatest=p.tableFields
        d.tableFieldsOverflow=p.tableFieldsOverflow
    end
end
local function positionsOut(dst)
    local keys={}
    for i in pairs(dst) do keys[#keys+1]=i end
    table.sort(keys)
    local out={}
    for _,i in ipairs(keys) do
        local d=dst[i]
        local types,ntypes={},0
        for t,c in pairs(d.types) do
            types[#types+1]={type=t,count=c}
            if t~="nil" then ntypes=ntypes+1 end
        end
        table.sort(types,function(a,b) if a.count~=b.count then return a.count>b.count end return a.type<b.type end)
        local vals
        if d.distinctN>0 and not d.overflow then
            vals={}
            for k in pairs(d.distinct) do vals[#vals+1]=k end
            table.sort(vals)
        end
        local role
        if ntypes>1 then role="type_unstable"
        elseif d.samples<3 then role="insufficient_samples"
        elseif d.distinctN==1 and not d.overflow then role="constant_observed"
        else role="varying_observed" end
        out[#out+1]={position=i,types=types,samples=d.samples,min=d.min,max=d.max,distinctValues=vals,distinctOverflow=d.overflow or nil,
            longStrings=d.longStrings>0 and d.longStrings or nil,instanceClass=d.instanceClass,role=role,evidence="observed_only",
            tableFields=d.tableFieldsLatest,tableFieldsNote=d.tableFieldsLatest and "latest_scan_only" or nil}
    end
    return out
end
local function remoteEntry(db,id)
    local e=db.remotes[id]
    if not e then
        e={remoteId=id,outgoing=0,incoming=0,returns=0,sigs={},positions={},argCounts={},scansWithCalls=0}
        db.remotes[id]=e
    end
    return e
end
local function mergeRemotes(db,snap)
    local rep={updated=0,new=0,inventory=0}
    local seq=snap.sequence
    for _,c in ipairs(snap.communication and snap.communication.remotes or {}) do
        local id=c.remoteId or c.path
        local isNew=db.remotes[id]==nil
        local e=remoteEntry(db,id)
        if isNew then rep.new=rep.new+1 else rep.updated=rep.updated+1 end
        e.path=c.path;e.className=c.className
        e.outgoing=e.outgoing+(c.outgoing or 0);e.incoming=e.incoming+(c.incoming or 0)
        if type(c.returns)=="number" then e.returns=e.returns+c.returns end
        for _,sg in ipairs(c.signatures or {}) do e.sigs[sg.signature]=(e.sigs[sg.signature] or 0)+(sg.count or 0) end
        if c.paramSchema then
            sumInto(e.argCounts,c.paramSchema.argCounts)
            mergePositions(e.positions,c.paramSchema.positions)
        end
        e.samplesLatest=c.samples
        for _,cc in ipairs(c.callers or {}) do
            e.callers=e.callers or {}
            local ck=tostring(cc.script or cc.source).."|"..tostring(cc.func or "?")
            local x=e.callers[ck]
            if x then x.count=x.count+(cc.count or 0)
            else
                local n=0
                for _ in pairs(e.callers) do n=n+1 end
                if n<12 then e.callers[ck]={script=cc.script,source=cc.source,func=cc.func,line=cc.line,count=cc.count or 0}
                else e.callersOverflow=(e.callersOverflow or 0)+(cc.count or 0) end
            end
        end
        if c.callersOverflow then e.callersOverflow=(e.callersOverflow or 0)+c.callersOverflow end
        if c.minGapSeconds and (not e.minGapSeconds or c.minGapSeconds<e.minGapSeconds) then e.minGapSeconds=c.minGapSeconds end
        e.medianGapLatest=c.medianGapSeconds or e.medianGapLatest
        e.firstScan=e.firstScan or seq;e.lastScan=seq
        if (c.outgoing or 0)+(c.incoming or 0)>0 then e.scansWithCalls=e.scansWithCalls+1 end
    end
    for _,it in ipairs(snap.remoteInventory and snap.remoteInventory.items or {}) do
        local id=it.remoteId or it.path
        local e=remoteEntry(db,id)
        e.path=e.path or it.path;e.className=e.className or it.className
        e.inventory=it;e.firstScan=e.firstScan or seq;e.lastScan=seq
        rep.inventory=rep.inventory+1
    end
    return rep
end
local function mergeLinks(db,snap)
    local rep=0
    for _,l in ipairs(snap.serverLink and snap.serverLink.remotes or {}) do
        local id=l.remoteId or l.remote
        local e=db.links[id]
        if not e then e={remoteId=id,observedCalls=0,outcomes={},effects={},notices={},byArgs={}};db.links[id]=e end
        e.remote=l.remote
        e.observedCalls=e.observedCalls+(l.observedCalls or 0)
        sumInto(e.outcomes,l.outcomes)
        for _,ef in ipairs(l.stateEffects or {}) do
            local d=e.effects[ef.key]
            if not d then d={changes=0,sum=0};e.effects[ef.key]=d end
            local n=ef.changes or 0
            d.changes=d.changes+n
            d.sum=d.sum+(ef.avgDelta or 0)*n
            if type(ef.min)=="number" and (d.min==nil or ef.min<d.min) then d.min=ef.min end
            if type(ef.max)=="number" and (d.max==nil or ef.max>d.max) then d.max=ef.max end
        end
        for _,n in ipairs(l.failureNotices or {}) do
            local present=false
            for _,x in ipairs(e.notices) do if x==n then present=true;break end end
            if not present and #e.notices<8 then e.notices[#e.notices+1]=n end
        end
        for _,b in ipairs(l.byArguments or {}) do
            local d=e.byArgs[b.args]
            if not d then
                local c=0
                for _ in pairs(e.byArgs) do c=c+1 end
                if c<12 then d={stateChanged=0,noChange=0,failureMessage=0};e.byArgs[b.args]=d end
            end
            if d then
                d.stateChanged=d.stateChanged+(b.stateChanged or 0)
                d.noChange=d.noChange+(b.noChange or 0)
                d.failureMessage=d.failureMessage+(b.failureMessage or 0)
            end
        end
        e.hypothesesLatest=l.hypotheses;e.hypothesisStatusLatest=l.hypothesisStatus
        e.lastScan=snap.sequence
        rep=rep+1
    end
    return rep
end
local function fingerprint(e)
    local parts={}
    for k,v in pairs(e) do
        if k~="id" then
            local t=type(v)
            if t=="table" then parts[#parts+1]=k.."#"..#v
            elseif t=="string" or t=="number" or t=="boolean" then parts[#parts+1]=k.."="..tostring(v) end
        end
    end
    table.sort(parts)
    return table.concat(parts,";")
end
local function mergeScripts(db,snap)
    local rep={new=0,unchanged=0,updated=0,keptBetter=0}
    local sl=snap.sourceLayer
    if type(sl)~="table" then return rep end
    for _,e in ipairs(sl.scripts or {}) do
        local key=tostring(e.path).."|"..tostring(e.className)
        local fp=fingerprint(e)
        local s=db.scripts[key]
        if not s then
            db.scripts[key]={key=key,entry=e,fp=fp,firstScan=snap.sequence,lastScan=snap.sequence,seen=1,versions=1}
            rep.new=rep.new+1;db.counters.scriptsNew=db.counters.scriptsNew+1
        else
            s.seen=s.seen+1;s.lastScan=snap.sequence
            if s.fp==fp then
                rep.unchanged=rep.unchanged+1;db.counters.scriptsUnchanged=db.counters.scriptsUnchanged+1
            elseif e.status=="ok" or s.entry.status~="ok" then
                s.entry=e;s.fp=fp;s.versions=s.versions+1;s.lastAttemptStatus=nil
                rep.updated=rep.updated+1;db.counters.scriptsUpdated=db.counters.scriptsUpdated+1
            else
                s.lastAttemptStatus=e.status
                rep.keptBetter=rep.keptBetter+1
            end
        end
    end
    local ok=0
    for _,s in pairs(db.scripts) do if s.entry.status=="ok" then ok=ok+1 end end
    db.sourceKnownOk=ok
    db.sourceClientScripts=math.max(db.sourceClientScripts,sl.clientScripts or 0)
    db.sourceRemaining=math.max(0,db.sourceClientScripts-ok)
    return rep
end
function M.sourceSkipSet(db)
    if (db.sourceRemaining or 0)<=0 then return nil end
    local set,n={},0
    for key,s in pairs(db.scripts) do
        if s.entry.status=="ok" then set[key]=true;n=n+1 end
    end
    if n==0 then return nil end
    return set
end
local function mergeSeries(db,snap)
    local n=0
    for _,s in ipairs(snap.stateSeries and snap.stateSeries.series or {}) do
        if (s.changes or 0)>0 then
            local d=db.series[s.key]
            if not d then d={key=s.key,noisy=s.noisy,segments={}};db.series[s.key]=d end
            if s.noisy then d.noisy=true end
            d.segments[#d.segments+1]={scan=snap.sequence,changes=s.changes,points=s.points}
            if #d.segments>SERIES_SEG_CAP then table.remove(d.segments,1) end
            n=n+1
        end
    end
    return n
end
local function mergeRaw(db,snap)
    local c=snap.communication or {}
    local rep={added=0,duplicates=0,dropped=0}
    local function add(list,cap,keyPrefix,items,counterDrop)
        for i,x in ipairs(items or {}) do
            local k=keyPrefix..(x.callIndex or i)
            if db.rawKeys[k] then
                rep.duplicates=rep.duplicates+1;db.counters.rawDuplicatesSkipped=db.counters.rawDuplicatesSkipped+1
            elseif #list>=cap then
                rep.dropped=rep.dropped+1;db.counters[counterDrop]=db.counters[counterDrop]+1
            else
                db.rawKeys[k]=true
                if x.scanId==nil then x.scanId=snap.scanId end
                list[#list+1]=x
                rep.added=rep.added+1;db.counters.rawAdded=db.counters.rawAdded+1
            end
        end
    end
    add(db.rawCalls,RAW_CAP,tostring(snap.scanId)..":out:",c.rawCalls,"rawDropped")
    add(db.rawIncoming,RAWIN_CAP,tostring(snap.scanId)..":in:",c.rawIncoming,"rawIncomingDropped")
    return rep
end

local PLAY_TOTAL_CAP,PLAY_SEG_CAP=60000,20
function M.mergePlaytest(db,seg)
    db.playtest=db.playtest or {segments={},totalEvents=0}
    local pt=db.playtest
    if #pt.segments>=PLAY_SEG_CAP then return {skipped=true,reason="segment_cap"} end
    local ev=seg.events or {}
    local keep,over=ev,0
    if pt.totalEvents+#ev>PLAY_TOTAL_CAP then
        local room=math.max(0,PLAY_TOTAL_CAP-pt.totalEvents)
        keep={}
        for i=1,room do keep[i]=ev[i] end
        over=#ev-room
    end
    pt.totalEvents=pt.totalEvents+#keep
    local n=#pt.segments+1
    pt.segments[n]={segment=n,startedAtUnix=seg.startedAtUnix,elapsedSeconds=seg.elapsedSeconds,mode=seg.mode,count=#keep,
        eventsOmittedByMasterCap=over,dropped=seg.dropped,watched=seg.watched,highFrequencyObjects=seg.highFrequencyObjects,
        limits=seg.limits,initialGuiState=seg.initialGuiState,events=keep}
    return {segment=n,events=#keep,omitted=over}
end
function M.playtestList(db)
    local out,pt={}, db.playtest
    if not pt then return out end
    for _,sg in ipairs(pt.segments) do
        for _,e in ipairs(sg.events) do
            out[#out+1]={segment=sg.segment,t=e.t,kind=e.kind,id=e.id,className=e.className,path=e.path,field=e.field,value=e.value,previous=e.previous,scope=e.scope}
        end
    end
    return out
end
-- Gop remote tho dang co trong comm vao Master ngay (khong can quet). Khoa scanId:idx nen lan quet sau gop lai se bi bo qua trung.
function M.mergeLiveRaw(db,comm)
    return mergeRaw(db,{scanId=comm.scanId,communication={rawCalls=comm.rawCalls,rawIncoming=comm.rawIncoming}})
end
local EXTRA_CAP=4000
function M.mergeExtra(db,snap)
    local x=snap.extraCoverage
    if type(x)~="table" or x.schema==nil then return {skipped=true,reason="no_extra_coverage"} end
    db.extra=db.extra or {nilInstances={},modules={},scripts={},merged={},n={},dropped={},status={}}
    local e=db.extra
    if e.merged[snap.scanId] then return {skipped=true,reason="already_merged"} end
    e.merged[snap.scanId]=true
    local latest={scanId=snap.scanId,sequence=snap.sequence,status=x.status}
    local added=0
    for _,kind in ipairs({"nilInstances","modules","scripts"}) do
        local src=x[kind] or {}
        local meta={}
        for k,v in pairs(src) do if k~="items" then meta[k]=v end end
        latest[kind]=meta
        e.status[kind]=src.failed and "failed" or (src.supported and "supported" or "unsupported")
        local dst=e[kind]
        for _,it in ipairs(src.items or {}) do
            local k=tostring(it.className).."|"..tostring(it.path)
            local d=dst[k]
            if not d then
                if (e.n[kind] or 0)>=EXTRA_CAP then
                    e.dropped[kind]=(e.dropped[kind] or 0)+1
                else
                    d={className=it.className,name=it.name,path=it.path,category=it.category,firstScan=snap.sequence,seen=0,copiesMax=0}
                    dst[k]=d;e.n[kind]=(e.n[kind] or 0)+1;added=added+1
                end
            end
            if d then
                d.lastScan=snap.sequence;d.seen=d.seen+1;d.scope=it.scope or d.scope
                d.copiesLatest=it.copies;d.copiesMax=math.max(d.copiesMax,it.copies or 1);d.childCountLatest=it.childCount
            end
        end
    end
    e.latest=latest
    return {added=added,status=x.status}
end
function M.extraList(db)
    local out,e={}, db.extra
    if not e then return out end
    for _,kind in ipairs({"nilInstances","modules","scripts"}) do
        local keys={}
        for k in pairs(e[kind]) do keys[#keys+1]=k end
        table.sort(keys)
        for _,k in ipairs(keys) do
            local d=e[kind][k]
            out[#out+1]={kind=kind,className=d.className,name=d.name,path=d.path,scope=d.scope,category=d.category,
                firstScan=d.firstScan,lastScan=d.lastScan,scansSeen=d.seen,copiesLatest=d.copiesLatest,copiesMax=d.copiesMax,childCountLatest=d.childCountLatest}
        end
    end
    return out
end

function M.merge(db,snap,yield)
    if db.merged[snap.scanId] then
        db.counters.duplicateMergesRefused=db.counters.duplicateMergesRefused+1
        return {skipped=true,reason="scan_already_merged",scanId=snap.scanId}
    end
    db.merged[snap.scanId]=true
    local rep={scanId=snap.scanId,sequence=snap.sequence,mergedAtUtc=utc(),
        commSegmentSeconds=snap.communication and snap.communication.secondsRecording or nil}
    rep.objects=mergeObjects(db,snap,yield)
    rep.remotes=mergeRemotes(db,snap)
    rep.serverLinks=mergeLinks(db,snap)
    rep.scripts=mergeScripts(db,snap)
    rep.seriesKeys=mergeSeries(db,snap)
    rep.raw=mergeRaw(db,snap)
    db.scans[#db.scans+1]=rep
    db.latest={scanId=snap.scanId,sequence=snap.sequence,streamingEnabled=snap.streamingEnabled}
    return rep
end

-- Snapshot gia tu du lieu hop nhat de V8M danh gia bang chung gop tu moi lan quet.
function M.pseudoSnap(db,latest)
    local recs={}
    for _,key in ipairs(db.order) do recs[#recs+1]=db.objects[key].rec end
    local items,commList,linkList,scripts={}, {}, {}, {}
    for id,e in pairs(db.remotes) do
        if e.inventory then items[#items+1]=e.inventory end
        if e.outgoing+e.incoming>0 then
            local sigs={}
            for s,c in pairs(e.sigs) do sigs[#sigs+1]={signature=s,count=c} end
            table.sort(sigs,function(a,b) if a.count~=b.count then return a.count>b.count end return a.signature<b.signature end)
            commList[#commList+1]={remoteId=id,path=e.path,className=e.className,outgoing=e.outgoing,incoming=e.incoming,signatures=sigs}
        end
    end
    for id,l in pairs(db.links) do
        local effs={}
        for k,d in pairs(l.effects) do effs[#effs+1]={key=k,changes=d.changes,avgDelta=d.changes>0 and d.sum/d.changes or 0,min=d.min,max=d.max} end
        table.sort(effs,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
        linkList[#linkList+1]={remoteId=id,remote=l.remote,observedCalls=l.observedCalls,outcomes=l.outcomes,stateEffects=effs,failureNotices=l.notices}
    end
    for _,s in pairs(db.scripts) do scripts[#scripts+1]=s.entry end
    local sl=latest.sourceLayer or {}
    return {records=recs,remoteInventory={items=items,itemsOmitted=0},
        sourceLayer={status=sl.status,scripts=scripts,serverScriptsSkipped=sl.serverScriptsSkipped,truncatedByCap=sl.truncatedByCap,clientScripts=db.sourceClientScripts},
        communication={status="recorded",remotes=commList},serverLink={remotes=linkList},
        unifiedReport=latest.unifiedReport,streamingEnabled=latest.streamingEnabled}
end
function M.analyze(db,latest,V8M,yield)
    local res=V8M.build(M.pseudoSnap(db,latest),yield)
    res.mechanisms.basis="master_database"
    res.mechanisms.scansMerged=#db.scans
    db.analysis=res
    return res
end

local function callersList(map)
    if not map then return nil end
    local list={}
    for _,c in pairs(map) do list[#list+1]={script=c.script,source=c.source,func=c.func,line=c.line,count=c.count} end
    table.sort(list,function(a,b) if a.count~=b.count then return a.count>b.count end return tostring(a.source)<tostring(b.source) end)
    return list
end
function M.remotesOut(db)
    local out={}
    for id,e in pairs(db.remotes) do
        local sigs={}
        for s,c in pairs(e.sigs) do sigs[#sigs+1]={signature=s,count=c} end
        table.sort(sigs,function(a,b) if a.count~=b.count then return a.count>b.count end return a.signature<b.signature end)
        while #sigs>8 do sigs[#sigs]=nil end
        out[#out+1]={remoteId=id,path=e.path,className=e.className,outgoing=e.outgoing,incoming=e.incoming,returns=e.returns,
            scansWithCalls=e.scansWithCalls,firstScan=e.firstScan,lastScan=e.lastScan,signatures=sigs,
            paramSchema={status="Observed",definitionAvailable=false,argCounts=e.argCounts,positions=positionsOut(e.positions),
                note="Gop tu moi lan quet da hop nhat (evidence=observed_only); khong phai dinh nghia API."},
            minGapSeconds=e.minGapSeconds,medianGapLatest=e.medianGapLatest,inventory=e.inventory,samplesLatest=e.samplesLatest,
            callers=callersList(e.callers),callersOverflow=e.callersOverflow,callersNote="Script/ham goi that (debug.info + getcallingscript) tai thoi diem hook; khong co neu executor khong ho tro."}
    end
    table.sort(out,function(a,b)
        local ta,tb=a.outgoing+a.incoming,b.outgoing+b.incoming
        if ta~=tb then return ta>tb end
        return tostring(a.path)<tostring(b.path)
    end)
    return out
end
function M.linksOut(db)
    local out={}
    for id,l in pairs(db.links) do
        local effs={}
        for k,d in pairs(l.effects) do effs[#effs+1]={key=k,changes=d.changes,avgDelta=d.changes>0 and d.sum/d.changes or 0,min=d.min,max=d.max} end
        table.sort(effs,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
        local byArgs={}
        for a,d in pairs(l.byArgs) do byArgs[#byArgs+1]={args=a,stateChanged=d.stateChanged,noChange=d.noChange,failureMessage=d.failureMessage} end
        table.sort(byArgs,function(a,b) return a.args<b.args end)
        out[#out+1]={remoteId=id,remote=l.remote,observedCalls=l.observedCalls,outcomes=l.outcomes,stateEffects=effs,failureNotices=l.notices,
            byArguments=byArgs,hypothesesLatest=l.hypothesesLatest,hypothesesNote="latest_scan_only; thresholds from few samples"}
    end
    table.sort(out,function(a,b) if a.observedCalls~=b.observedCalls then return a.observedCalls>b.observedCalls end return tostring(a.remote)<tostring(b.remote) end)
    return out
end

-- Advanced Debug: kiem tra nhat quan + giai thich nguyen nhan co the.
function M.integrity(db,snap)
    local issues={}
    local function add(code,sev,what,cause,evidence,nextStep)
        issues[#issues+1]={code=code,severity=sev,what=what,probableCause=cause,evidence=evidence,nextStep=nextStep}
    end
    local last=db.scans[#db.scans]
    if not last then add("merge_not_run","error","Master Database chua co lan hop nhat nao.","Hop nhat that bai hoac chua quet.",{}, "Xem log 'Master'.") return issues end
    local c=snap and snap.communication
    if type(c)=="table" and type(c.remotes)=="table" then
        local so,si=0,0
        for _,r in ipairs(c.remotes) do so=so+(r.outgoing or 0);si=si+(r.incoming or 0) end
        if #c.remotes<150 and (so~=(c.outgoingCalls or 0) or si~=(c.incomingEvents or 0)) then
            add("remote_counter_mismatch","warn","Tong theo tung Remote khac bo dem toan cuc.","Hai bo dem cap nhat o hai buoc khac nhau, hoac Remote bi bo qua do gioi han so Remote.",
                {perRemoteOut=so,globalOut=c.outgoingCalls,perRemoteIn=si,globalIn=c.incomingEvents},"Doi chieu COMM_MAX_REMOTES va droppedEvents.")
        elseif #c.remotes>=150 then
            add("remote_list_truncated","info","Danh sach Remote cat o 150 muc; tong so khong doi chieu duoc.","Gioi han xuat.",{listed=#c.remotes},"Dung Master (04_COMMUNICATION) de xem day du.")
        end
        local rawN=type(c.rawCalls)=="table" and #c.rawCalls or 0
        if (c.outgoingCalls or 0)>0 and rawN/(c.outgoingCalls) < 0.5 then
            add("raw_coverage_low","info","Chi mot phan lan goi Remote co ban ghi tho (preState/stateDiff).","Quan sat bi gioi han tan suat (toi da 6 dong thoi, >=0.25s moi Remote) hoac cham tran RAW.",
                {rawCalls=rawN,outgoingCalls=c.outgoingCalls,droppedRaw=db.counters.rawDropped},"Thao tac cham hon / lap lai nhieu lan cung hanh dong de co du mau.")
        end
        if c.status=="limited_no_client_to_server_hook" then
            add("no_outgoing_hook","warn","Khong ghi duoc luong client->server.","Executor khong ho tro hookmetamethod/getnamecallmethod.",{hook=c.hook},"Chi co du lieu OnClientEvent va Remote Inventory.")
        elseif c.status=="hook_ready_no_calls_seen" then
            add("no_calls_recorded","warn","Hook san sang nhung chua ghi duoc lan goi nao.","Chua thao tac gameplay trong khoang giua cac lan quet, hoac game goi Remote truoc khi RUM chay, hoac game dung kenh khac.",
                {secondsRecording=c.secondsRecording,remotesInInventory=snap.remoteInventory and snap.remoteInventory.total or nil},"Choi (mua/thu thap/tan cong) roi quet bo sung.")
        end
        if (c.secondsRecording or 0)<5 and (c.callsRecorded or 0)==0 then
            add("short_recording_window","info","Cua so ghi nhan ngan.","Quet lien tiep ngay sau lan truoc (doan ghi nhan chi tinh tu lan quet truoc).",{secondsRecording=c.secondsRecording},"Cho nguoi choi thao tac truoc khi quet.")
        end
    end
    if snap and type(snap.records)=="table" and last.objects.total~=#snap.records then
        add("object_accounting_mismatch","error","So doi tuong hop nhat khac so ban ghi cua lan quet.","Loi khoa dinh danh hoac ban ghi bi bo qua khi hop nhat.",{merged=last.objects.total,snapshot=#snap.records},"Bao loi kem log.")
    end
    if last.objects.duplicatePaths>0 then
        add("duplicate_paths","info","Co path trung nhau; da phan biet bang thu tu xuat hien (path|class#n).","Nhieu Instance cung ten cung cha.",{duplicatePaths=last.objects.duplicatePaths},"Thu tu co the doi giua cac lan quet neu game tao/xoa dong thoi; doi tuong trung ten co the bi gan nham.")
    end
    if last.objects.notObserved>0 then
        if snap and snap.streamingEnabled then
            add("objects_not_observed_streaming","info","Mot so doi tuong da thay truoc do khong con quan sat duoc.","StreamingEnabled co the da giai phong doi tuong ngoai tam nhin; khong co nghia doi tuong bi xoa.",{count=last.objects.notObserved},"Di chuyen toi vung do roi quet bo sung.")
        else
            add("objects_not_observed","warn","Mot so doi tuong da thay truoc do khong con.","Doi tuong bi huy/di chuyen, hoac script cua game don dep.",{count=last.objects.notObserved},"Xem 08_LIFECYCLE.")
        end
    end
    local sl=snap and snap.sourceLayer
    if type(sl)=="table" then
        if sl.status=="partial_time_budget" or sl.status=="partial_script_cap" then
            add("source_partial","warn","Doc source chua het.","Het ngan sach thoi gian hoac gioi han so script.",{status=sl.status,knownOk=db.sourceKnownOk,clientScripts=db.sourceClientScripts,remaining=db.sourceRemaining},"Quet bo sung: lan sau tu bo qua script da doc xong va doc phan con lai.")
        elseif sl.status=="decompile_unavailable" then
            add("source_unavailable","warn","Khong doc duoc source client.","Executor khong co decompile.",{},"Xuat source tu Studio.")
        end
        local caps,lexErr,unb=0,0,0
        for _,s in pairs(db.scripts) do
            if s.entry.capsHit then caps=caps+1 end
            if s.entry.lexError then lexErr=lexErr+1 end
            if (s.entry.unbalancedBlocks or 0)~=0 then unb=unb+1 end
        end
        if caps+lexErr+unb>0 then
            add("source_analysis_limits","info","Mot so script phan tich khong day du.","Cham gioi han so muc, loi tokenizer hoac khoi lenh khong can bang.",{capsHit=caps,lexError=lexErr,unbalancedBlocks=unb},"Ket luan tu cac script nay chi mang tinh tham khao.")
        end
    end
    if snap and (snap.errors or 0)>0 then
        add("record_read_errors","warn","Co loi khi doc thuoc tinh/ban ghi.","Property khong doc duoc hoac loi chuyen kieu.",{errors=snap.errors},"Xem Debug muc DETAIL.")
    end
    if db.counters.duplicateMergesRefused>0 then
        add("duplicate_merge_refused","info","Mot lan quet bi hop nhat lap va da bi tu choi.","Chong trung hoat dong dung.",{refused=db.counters.duplicateMergesRefused},"Khong can xu ly.")
    end
    return issues
end

-- Ke hoach xuat Master theo danh muc (moi danh muc chia phan neu lon; khong bo bot im lang).
local function objectOut(db,key)
    local o=db.objects[key];local r=o.rec
    return {key=key,instanceIdLastScan=r.instanceId,parentIdLastScan=r.parentId,name=r.name,className=r.className,path=r.path,category=r.category,root=r.root,
        scope=r.scope,depth=r.depth,childCount=r.childCount,worldPosition=r.worldPosition,npc=r.npc,
        properties=r.properties,attributes=r.attributes,tags=r.tags,
        lifecycle={firstScan=o.first,lastScan=o.last,scansSeen=o.seen,present=o.present,appearances=o.appearances,disappearances=o.disappearances,lastAbsentScan=o.lastAbsentScan},
        changes=o.changes>0 and o.changes or nil,recentChanges=#o.log>0 and o.log or nil}
end
local function slice(list,i,size)
    local out={}
    for k=(i-1)*size+1,math.min(#list,i*size) do out[#out+1]=list[k] end
    return out
end
function M.categories(db)
    local scriptKeys={}
    for k in pairs(db.scripts) do scriptKeys[#scriptKeys+1]=k end
    table.sort(scriptKeys)
    local remotes=M.remotesOut(db)
    local links=M.linksOut(db)
    local seriesKeys={}
    for k in pairs(db.series) do seriesKeys[#seriesKeys+1]=k end
    table.sort(seriesKeys)
    local function parts(n,size) return math.max(1,math.ceil(n/size)) end
    local extraEntries=M.extraList(db)
    local playEntries=M.playtestList(db)
    return {
        {id="02_EXPLORER",parts=parts(#db.order,15000),build=function(i)
            local list={}
            for k=(i-1)*15000+1,math.min(#db.order,i*15000) do list[#list+1]=objectOut(db,db.order[k]) end
            return {objects=list,totalObjects=#db.order}
        end},
        {id="03_SOURCE",parts=parts(#scriptKeys,120),build=function(i)
            local list={}
            for k=(i-1)*120+1,math.min(#scriptKeys,i*120) do
                local s=db.scripts[scriptKeys[k]]
                list[#list+1]={key=s.key,firstScan=s.firstScan,lastScan=s.lastScan,scansSeen=s.seen,versions=s.versions,lastAttemptStatus=s.lastAttemptStatus,entry=s.entry}
            end
            return {scripts=list,totalScripts=#scriptKeys,knownOk=db.sourceKnownOk,clientScripts=db.sourceClientScripts,remaining=db.sourceRemaining}
        end},
        {id="04_COMMUNICATION",parts=parts(#remotes,100),build=function(i)
            return {remotes=slice(remotes,i,100),totalRemotes=#remotes,serverLinks=(i==1) and links or nil,
                note="Tong hop tu moi lan quet; dem cong don; moi lan quet la mot doan ghi nhan rieng (khong trung)."}
        end},
        {id="04b_RAW_CALLS",parts=parts(#db.rawCalls,1500),build=function(i)
            return {rawCalls=slice(db.rawCalls,i,1500),totalRawCalls=#db.rawCalls,dropped=db.counters.rawDropped,
                rawIncoming=(i==1) and db.rawIncoming or nil,rawIncomingDropped=db.counters.rawIncomingDropped,
                note="Moi dong gan scanId. Du lieu co the chua thong tin nguoi choi; kiem tra truoc khi chia se."}
        end},
        {id="04c_MODULE_CALLS",parts=parts(#V7.modlog.calls,1500),build=function(i)
            local ml=V7.modlog
            return {moduleCalls=slice(ml.calls,i,1500),totalModuleCalls=#ml.calls,dropped=ml.dropped,noisySkipped=ml.noisySkipped,
                hookStatus=ml.status,hookedFunctions=(i==1) and ml.hooked or nil,liveLogFile=ml.liveFile,
                note="Log theo session tu module ReplicatedStorage.Shared.Remotes (Invoke/Fire/Send tra ket qua; Function/Event/Get la tra cuu). Bo qua remote spam Data/Analytics/Leaderboards (chi dem noisySkipped). Co the chua du lieu nguoi choi; kiem tra truoc khi chia se."}
        end},
        {id="04d_EXTRA_COVERAGE",parts=parts(#extraEntries,3000),build=function(i)
            local e=db.extra or {}
            return {extraCoverage=slice(extraEntries,i,3000),totalEntries=#extraEntries,
                latest=(i==1) and e.latest or nil,status=(i==1) and e.status or nil,dropped=e.dropped,
                note="Instance nil-parent, module da nap (getloadedmodules) va script (getscripts) nam ngoai cac root da quet. Chi metadata; 'status' cho biet executor co ho tro tung ham khong; muc khong co mat khong nghia la game khong co. Core scripts bi loai."}
        end},
        {id="04e_PLAYTEST_EVENTS",parts=parts(#playEntries,5000),build=function(i)
            local pt=db.playtest
            local segs
            if i==1 and pt then
                segs={}
                for _,sg in ipairs(pt.segments) do
                    local m={}
                    for k,v in pairs(sg) do if k~="events" then m[k]=v end end
                    segs[#segs+1]=m
                end
            end
            return {playtestEvents=slice(playEntries,i,5000),totalEvents=#playEntries,segments=segs,
                note="Su kien ghi LIEN TUC khi playtest (nut REC), moi lan bat/tat la 1 segment. t = giay ke tu luc bat segment (startedAtUnix). Chi tin hieu client; co tran theo doi tuong/lop moi phut (xem dropped, highFrequencyObjects). Cac su kien gan nhau khong chung minh nhan qua."}
        end},
        {id="05_GAMEPLAY",parts=1,build=function()
            local a=db.analysis or {}
            return {mechanismAnalysis=a.mechanisms,featureReadiness=a.readiness,missingData=a.missing,genre=a.genre,
                note="Tinh tren bang chung hop nhat tu moi lan quet (basis=master_database). Goi y, chua xac minh."}
        end},
        {id="06_STATE",parts=parts(#seriesKeys,150),build=function(i)
            local list={}
            for k=(i-1)*150+1,math.min(#seriesKeys,i*150) do list[#list+1]=db.series[seriesKeys[k]] end
            return {series=list,totalKeys=#seriesKeys,
                note="Moi khoa co toi da 10 doan (moi doan = 1 lan quet), t tinh tu dau doan. Tuong quan thoi gian khong phai nhan qua."}
        end},
        {id="08_LIFECYCLE",parts=1,build=function()
            local gone,changed={}, {}
            for _,key in ipairs(db.order) do
                local o=db.objects[key]
                if not o.present and #gone<500 then gone[#gone+1]={key=key,className=o.rec.className,lastScan=o.last,absentSince=o.lastAbsentScan} end
                if o.changes>0 then changed[#changed+1]={key=key,changes=o.changes,lastChange=o.log[#o.log]} end
            end
            table.sort(changed,function(a,b) if a.changes~=b.changes then return a.changes>b.changes end return a.key<b.key end)
            while #changed>300 do changed[#changed]=nil end
            return {scansMerged=db.scans,notObservedSample=gone,topChanged=changed}
        end},
    }
end
return M
end)()
masterDb=MDB.new(V7.sessionId)
debugExtra=function()
    local db=masterDb
    local present,remotes=0,0
    for _,k in ipairs(db.order) do if db.objects[k].present then present=present+1 end end
    for _ in pairs(db.remotes) do remotes=remotes+1 end
    local c=db.counters
    local out={"","== MASTER DATABASE ==",
        ("scans=%d objects=%d (present %d) remotes=%d scripts ok=%d/%d rawCalls=%d"):format(#db.scans,#db.order,present,remotes,db.sourceKnownOk,db.sourceClientScripts,#db.rawCalls),
        ("dedupe: objectsNew=%d reused=%d changed=%d scriptsUnchanged=%d rawDuplicatesSkipped=%d mergesRefused=%d rawDropped=%d"):format(
            c.objectsNew,c.objectsReused,c.objectsChanged,c.scriptsUnchanged,c.rawDuplicatesSkipped,c.duplicateMergesRefused,c.rawDropped)}
    for _,i in ipairs(db.lastIssues or {}) do
        local ev={}
        for k,v in pairs(i.evidence or {}) do ev[#ev+1]=tostring(k).."="..tostring(v) end
        table.sort(ev)
        out[#out+1]=("ISSUE [%s] %s: %s | nguyen nhan: %s | bang chung: %s | buoc tiep: %s"):format(i.severity,i.code,i.what,i.probableCause,table.concat(ev,", "),i.nextStep)
    end
    out[#out+1]="== END MASTER =="
    out[#out+1]=""
    return out
end


