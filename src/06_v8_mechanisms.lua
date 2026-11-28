-- =====================================================================
-- V8 MECHANISM ANALYSIS (Batch 2). Chi doc du lieu da thu thap trong snapshot.
-- Khong gui Remote, khong tu dong hoa. Nhan dien theo TU KHOA chi la goi y (Inferred).
-- Muc A khong bao gio duoc gan tu dong: can QA declaration + quy tac server.
-- =====================================================================
local V8M=(function()
local M={}
local CATS={
 {"Combat","Combat",{"combat","attack","damage","fight","punch","kick","swing","enemy","mob"}},
 {"Boss","Combat",{"boss","raid"}},
 {"Skills","Combat",{"skill","ability","spell","cast","ultimate"}},
 {"Weapons","Combat",{"weapon","sword","gun","bow","blade","staff"}},
 {"Armor","Combat",{"armor","armour","shield","helmet"}},
 {"Buff","Combat",{"buff","boost","potion","powerup","bonus"}},
 {"Debuff","Combat",{"debuff","poison","stun","slow","burn","curse"}},
 {"Farming","Farming & Resources",{"farm","plant","crop","seed","soil","grow"}},
 {"Mining","Farming & Resources",{"mine","mining","ore","pickaxe","drill"}},
 {"Fishing","Farming & Resources",{"fish","fishing","rod","bait","catch"}},
 {"Gathering","Farming & Resources",{"gather","pickup","loot","resource"}},
 {"Harvesting","Farming & Resources",{"harvest","reap"}},
 {"Cooking","Farming & Resources",{"cook","recipe","kitchen","ingredient","food"}},
 {"Crafting","Farming & Resources",{"craft","forge","smelt","blueprint","workbench","anvil"}},
 {"Training","Progression",{"train","training","dummy","exercise","gym"}},
 {"Level","Progression",{"level","lvl","xp","exp","experience"}},
 {"Upgrade","Progression",{"upgrade","enhance"}},
 {"Evolution","Progression",{"evolve","evolution","mutate"}},
 {"Rebirth","Progression",{"rebirth","prestige","reborn"}},
 {"Ascension","Progression",{"ascend","ascension","transcend"}},
 {"SkillTree","Progression",{"skilltree","talent","perk","passive"}},
 {"Inventory","Inventory & Economy",{"inventory","backpack","hotbar"}},
 {"Storage","Inventory & Economy",{"storage","chest","vault","bank","stash"}},
 {"Equipment","Inventory & Economy",{"equip","equipment","loadout","gear","accessory"}},
 {"Economy","Inventory & Economy",{"coin","cash","gold","money","gem","currency","wallet","balance","price"}},
 {"Shop","Inventory & Economy",{"shop","store","buy","purchase","sell","merchant","vendor"}},
 {"Trading","Inventory & Economy",{"trade","trading","auction","market","exchange"}},
 {"Rewards","Inventory & Economy",{"reward","claim","daily","gift","prize","spin"}},
 {"Pet","Pet & Army",{"pet","animal"}},
 {"Army","Pet & Army",{"army","troop","soldier"}},
 {"Summon","Pet & Army",{"summon","gacha"}},
 {"Hatch","Pet & Army",{"hatch","egg","incubator"}},
 {"Fuse","Pet & Army",{"fuse","merge","combine","fusion"}},
 {"Companion","Pet & Army",{"companion","follower","partner","ally","minion"}},
 {"TeamSetup","Pet & Army",{"party","lineup","formation"}},
 {"World","World & Adventure",{"world","realm","island","biome"}},
 {"Zone","World & Adventure",{"zone","region","district"}},
 {"Teleport","World & Adventure",{"teleport","warp","portal","travel"}},
 {"Dungeon","World & Adventure",{"dungeon","gate","cave"}},
 {"Quest","World & Adventure",{"quest","mission","objective","bounty"}},
 {"Events","World & Adventure",{"festival","season"}},
 {"Exploration","World & Adventure",{"explore","discover","secret","landmark"}},
 {"Survival","Special",{"survival","hunger","thirst","oxygen","temperature","survive"}},
 {"Building","Special",{"build","building","construct","plot"}},
 {"Production","Special",{"produce","production","factory","generator","conveyor","machine","tycoon","dropper"}},
 {"TowerDefense","Special",{"tower","turret","defense","defence","wave","lane"}},
 {"Racing","Special",{"race","racing","lap","vehicle","car","finish"}},
 {"Collection","Special",{"collection","collectible","codex","album"}},
 {"Achievement","Special",{"achievement","badge","trophy","milestone"}},
 {"GameSpecific","Special",{}},
}
M.CATEGORY_COUNT=#CATS
local INDEX={}
for ci,c in ipairs(CATS) do
    for _,kw in ipairs(c[3]) do
        local l=INDEX[kw]
        if not l then l={};INDEX[kw]=l end
        l[#l+1]=ci
    end
end
local GENRES={
 {"Simulator",{Training=2,Rebirth=3,Upgrade=2,Economy=1,Shop=1,Level=1}},
 {"RPG/MMORPG",{Combat=2,Skills=2,Quest=3,Equipment=2,Level=1,Boss=1,Dungeon=1}},
 {"Pet Simulator",{Pet=3,Hatch=3,Summon=2,Fuse=2,Companion=1}},
 {"Tycoon",{Production=3,Economy=1,Building=2,Upgrade=1}},
 {"Fishing",{Fishing=4,Shop=1,Economy=1}},
 {"Farming",{Farming=4,Harvesting=3,Crafting=1}},
 {"Mining",{Mining=4,Upgrade=1,Economy=1}},
 {"Tower Defense",{TowerDefense=4,Army=1,Upgrade=1}},
 {"Survival",{Survival=4,Crafting=2,Building=2,Gathering=1}},
 {"Racing",{Racing=4}},
 {"Dungeon",{Dungeon=4,Boss=2,Combat=1}},
 {"Anime Fighting",{Combat=2,Skills=2,Training=2,Rebirth=1}},
 {"Open World",{World=2,Zone=2,Teleport=2,Exploration=2,Quest=1}},
 {"Strategy",{Army=3,Building=1,TeamSetup=1,Economy=1}},
 {"Trading",{Trading=4,Economy=1,Shop=1}},
 {"Sandbox/Building",{Building=4,Storage=1}},
}
local NOISE_CLASS={Part=true,MeshPart=true,UnionOperation=true,Decal=true,Texture=true,Attachment=true,Weld=true,WeldConstraint=true,Motor6D=true,SpecialMesh=true,Beam=true,Trail=true,ParticleEmitter=true,Sound=true,Fire=true,Smoke=true,Sparkles=true}
local function tokens(s)
    local out={}
    s=(tostring(s):gsub("(%l)(%u)","%1 %2"))
    for w in s:lower():gmatch("%a+") do out[#out+1]=w end
    return out
end
local function catsOf(name,set)
    for _,w in ipairs(tokens(name)) do
        local l=INDEX[w] or INDEX[(w:gsub("s$",""))]
        if l then for _,ci in ipairs(l) do set[ci]=true end end
    end
    return set
end
local function tailName(path)
    return tostring(path):match("([^%.]+)$") or tostring(path)
end
local function addUnique(list,item,cap,key)
    if #list>=cap then return end
    for _,x in ipairs(list) do if x==item or (key and type(x)=="table" and x[key]==item[key]) then return end end
    list[#list+1]=item
end
local function F(value,status,note)
    return {value=value,status=status,note=note}
end
local function empty(v)
    return v==nil or (type(v)=="table" and next(v)==nil)
end

function M.build(snap,yield)
    local ev={}
    local function E(ci)
        local e=ev[ci]
        if not e then
            e={recordHits=0,stateKeys={},samples={},remotes={},scripts={},calls={},outcomes={},conds={},formulas={},consts={},timing={},cool={},requires={},attrs={},refs={}}
            ev[ci]=e
        end
        return e
    end
    -- 1) records (chi ten, bo qua doi tuong do hoa)
    local recs=snap.records or {}
    local nameOnly=0
    for i=1,math.min(#recs,200000) do
        local r=recs[i]
        if r and r.scope=="ClientGame" and not NOISE_CLASS[r.className] then
            local set=catsOf(r.name,{})
            for ci in pairs(set) do
                local e=E(ci)
                e.recordHits=e.recordHits+1
                addUnique(e.samples,r.path,5)
                nameOnly=nameOnly+1
            end
        end
        if i%3000==0 and yield then yield() end
    end
    -- 2) remote inventory (ten)
    local inv=snap.remoteInventory and snap.remoteInventory.items or {}
    local remoteById={}
    for _,it in ipairs(inv) do
        local key=it.remoteId or it.path
        remoteById[key]={path=it.path,className=it.className,direction=it.direction,ambiguous=it.nameAmbiguous}
        for ci in pairs(catsOf(tailName(it.path),{})) do
            addUnique(E(ci).remotes,key,40)
        end
    end
    -- 3) source (ten script, ten remote, hang so, thuoc tinh)
    local scripts=snap.sourceLayer and snap.sourceLayer.scripts or {}
    for _,s in ipairs(scripts) do
        local set=catsOf(tailName(s.path),{})
        for _,rm in ipairs(s.remotes or {}) do catsOf(rm.name,set) end
        for _,c in ipairs(s.constants or {}) do catsOf(c.name,set) end
        for _,f in ipairs(s.functions or {}) do catsOf(f.name,set) end
        if s.attributes then
            for _,a in ipairs(s.attributes.reads or {}) do catsOf(a,set) end
            for _,a in ipairs(s.attributes.writes or {}) do catsOf(a,set) end
        end
        for ci in pairs(set) do
            local e=E(ci)
            addUnique(e.scripts,s.path,12)
            for _,c in ipairs(s.conditions or {}) do addUnique(e.conds,{path=s.path,line=c.line,text=c.text},4,"text") end
            for _,c in ipairs(s.formulas or {}) do addUnique(e.formulas,{path=s.path,line=c.line,text=c.text},3,"text") end
            for _,c in ipairs(s.constants or {}) do addUnique(e.consts,{path=s.path,line=c.line,name=c.name,value=c.value},8,"name") end
            for _,t in ipairs(s.timing or {}) do addUnique(e.timing,t,6) end
            for _,c in ipairs(s.cooldownPatterns or {}) do addUnique(e.cool,{path=s.path,line=c.line,text=c.text},3,"text") end
            for _,q in ipairs(s.requires or {}) do addUnique(e.requires,q,5) end
            for _,rm in ipairs(s.remotes or {}) do addUnique(e.refs,{path=s.path,line=rm.line,remote=rm.name,method=rm.method},6,"line") end
            for _,rc in ipairs(s.remoteCalls or {}) do addUnique(e.refs,{path=s.path,line=rc.line,remote=rc.expr,method=rc.method,inFunction=rc.fn},6,"line") end
        end
    end
    -- 4) communication quan sat + ket qua
    local commList=snap.communication and snap.communication.remotes or {}
    local linkList=snap.serverLink and snap.serverLink.remotes or {}
    local linkById={}
    for _,l in ipairs(linkList) do linkById[l.remoteId or l.remote]=l end
    for _,c in ipairs(commList) do
        local key=c.remoteId or c.path
        if (c.outgoing or 0)+(c.incoming or 0)>0 then
            for ci in pairs(catsOf(tailName(c.path),{})) do
                local e=E(ci)
                addUnique(e.remotes,key,40)
                e.calls[key]={path=c.path,out=c.outgoing or 0,inn=c.incoming or 0,signatures=c.signatures}
                local l=linkById[key]
                if l then e.outcomes[key]=l end
            end
            -- khoa trang thai doi sau khi goi Remote (tuong quan thoi gian, khong phai nhan qua)
            local l2=linkById[key]
            if l2 and (c.outgoing or 0)>0 then
                for _,ef in ipairs(l2.stateEffects or {}) do
                    for ci in pairs(catsOf(ef.key,{})) do
                        local e=E(ci)
                        e.calls[key]=e.calls[key] or {path=c.path,out=c.outgoing or 0,inn=c.incoming or 0,signatures=c.signatures}
                        e.outcomes[key]=l2
                        addUnique(e.stateKeys,ef.key,6)
                    end
                end
            end
        end
    end
    -- 5) tao ho so co che
    local list,weak={}, {}
    local gradeCounts={A=0,B=0,C=0,D=0,E=0}
    local detectedSet={}
    for ci,e in pairs(ev) do
        local nCalls,nOut,nChange=0,0,0
        for _,c in pairs(e.calls) do nCalls=nCalls+1 end
        for _,l in pairs(e.outcomes) do
            nOut=nOut+1
            if l.outcomes and (l.outcomes.state_changed or 0)>0 then nChange=nChange+1 end
        end
        local hasSource=#e.scripts>0
        local hasLogic=(#e.conds+#e.formulas+#e.consts)>0
        local score=math.min(e.recordHits,5)+#e.remotes*2+#e.scripts*2+nCalls*4+nChange*6
        local cat=CATS[ci]
        if ci==#CATS or score<3 then
            if score>0 and ci~=#CATS then weak[cat[1]]=score end
        else
            local status
            if nChange>0 then status="Observed"
            elseif hasSource and (nCalls>0 or #e.remotes>0) then status="Partial"
            else status="Inferred" end
            local grade
            if nChange>0 and hasLogic then grade="B"
            elseif nCalls>0 or (hasSource and hasLogic and #e.remotes>0) then grade="C"
            else grade="D" end
            gradeCounts[grade]=gradeCounts[grade]+1
            detectedSet[cat[1]]=score
            -- truong chi tiet
            local actions,inputs,effects,fails,outcomeCounts={}, {}, {}, {}, {}
            for key,c in pairs(e.calls) do
                actions[#actions+1]={remoteId=key,path=c.path,out=c.out,inn=c.inn}
                for _,sg in ipairs(c.signatures or {}) do addUnique(inputs,sg.signature,4) end
                local l=e.outcomes[key]
                if l then
                    for k,v in pairs(l.outcomes or {}) do outcomeCounts[k]=(outcomeCounts[k] or 0)+v end
                    for _,ef in ipairs(l.stateEffects or {}) do addUnique(effects,ef,8,"key") end
                    for _,fn in ipairs(l.failureNotices or {}) do addUnique(fails,fn,4) end
                end
            end
            local costC,rewC={}, {}
            for _,c in ipairs(e.consts) do
                local n=tostring(c.name):lower()
                if n:find("cost") or n:find("price") or n:find("fee") or n:find("require") then costC[#costC+1]=c end
                if n:find("reward") or n:find("drop") or n:find("chance") or n:find("gain") then rewC[#rewC+1]=c end
            end
            local sampleActionsNotObserved={}
            for _,key in ipairs(e.remotes) do
                if not e.calls[key] and remoteById[key] then sampleActionsNotObserved[#sampleActionsNotObserved+1]={remoteId=key,path=remoteById[key].path,nameAmbiguous=remoteById[key].ambiguous} end
                if #sampleActionsNotObserved>=8 then break end
            end
            local fields={
                System=F(cat[1],nChange>0 and "Observed" or "Inferred","group="..cat[2]),
                Entity=empty(e.samples) and F(nil,"Missing") or F(e.samples,"Inferred","chi ten Instance"),
                Action=#actions>0 and F(actions,"Observed") or (#sampleActionsNotObserved>0 and F(sampleActionsNotObserved,"Partial","Remote co ten lien quan, chua thay game goi") or F(nil,"Missing")),
                Input=#inputs>0 and F(inputs,"Observed","kieu tham so, khong phai schema day du") or F(nil,"Missing"),
                Condition=#e.conds>0 and F(e.conds,"Partial","trich theo mau chu tu source client") or F(nil,"Unavailable","dieu kien server khong doc duoc tu client"),
                Cost=#costC>0 and F(costC,"Partial","hang so co ten cost/price") or F(nil,"Missing"),
                StateBefore=#effects>0 and F({keys=(function() local k={};for _,ef in ipairs(effects) do k[#k+1]=ef.key end;return k end)()},"Partial","chi liet ke khoa trang thai; gia tri truoc nam trong serverLink.history") or F(nil,"Missing"),
                StateAfter=#effects>0 and F(effects,"Observed","delta quan sat; am/duong KHONG tu dong la chi phi/phan thuong") or F(nil,"Missing"),
                Duration=#e.timing>0 and F(e.timing,"Partial","gia tri wait() trong source") or F(nil,"Missing"),
                Cooldown=#e.cool>0 and F(e.cool,"Partial","mau so sanh thoi gian trong source") or F(nil,"Unavailable","cooldown server khong doc duoc; khoang cach giua cac lan goi khong phai cooldown"),
                Result=next(outcomeCounts) and F(outcomeCounts,"Observed") or F(nil,"Missing"),
                Reward=#rewC>0 and F(rewC,"Partial","hang so co ten reward/drop/chance") or F(nil,"Missing"),
                Failure=#fails>0 and F(fails,"Observed","thong bao UI/remote khop mau that bai") or F(nil,"Missing"),
                Dependency=#e.requires>0 and F(e.requires,"Partial","require() trong source") or F(nil,"Missing"),
                Limitation=F({"tu khoa chi la goi y","tuong quan thoi gian khong phai nhan qua","logic server khong doc duoc tu client"},"Observed"),
                Evidence=F({records=e.recordHits,remoteNames=#e.remotes,scripts=#e.scripts,observedRemotes=nCalls,outcomesChanged=nChange,stateKeysLinked=e.stateKeys},"Observed"),
                Confidence=F(math.floor(math.min(1,score/20)*100)/100,"Inferred","uncalibrated_heuristic"),
                SourceReference=#e.refs>0 and F(e.refs,"Partial") or (#e.scripts>0 and F(e.scripts,"Partial","duong dan script, khong co dong") or F(nil,"Missing")),
                Validation=F("not_verified","Missing","can QA declaration hoac test cua chu du an"),
            }
            local miss={}
            for name,f in pairs(fields) do if f.status=="Missing" or f.status=="Unavailable" then miss[#miss+1]=name end end
            table.sort(miss)
            fields.MissingData=F(miss,"Observed")
            list[#list+1]={system=cat[1],group=cat[2],status=status,readiness=grade,score=score,fields=fields}
        end
        if yield then yield() end
    end
    table.sort(list,function(a,b)
        if a.score~=b.score then return a.score>b.score end
        return a.system<b.system
    end)
    local omitted=0
    while #list>60 do list[#list]=nil;omitted=omitted+1 end
    -- 6) the loai
    local gl={}
    for _,g in ipairs(GENRES) do
        local sc,hit=0,{}
        for name,w in pairs(g[2]) do
            if detectedSet[name] then sc=sc+w;hit[#hit+1]=name end
        end
        table.sort(hit)
        if sc>0 then gl[#gl+1]={genre=g[1],score=sc,matchedSystems=hit} end
    end
    table.sort(gl,function(a,b) if a.score~=b.score then return a.score>b.score end return a.genre<b.genre end)
    while #gl>3 do gl[#gl]=nil end
    local genre={status="Inferred",calibration="uncalibrated_no_labeled_sample",
        top=gl,result=(gl[1] and gl[1].score>=4) and gl[1].genre or "Unknown",
        note="Dua tren he thong da goi y, khong dung PlaceId/ten game. Game lai cho phep nhieu the loai. Chua do precision/recall."}
    -- 7) du lieu con thieu
    local sl=snap.sourceLayer or {}
    local comm=snap.communication or {}
    local miss={items={},requestFromOwner={}}
    local function M1(code,detail,req)
        miss.items[#miss.items+1]={code=code,detail=detail}
        if req then miss.requestFromOwner[#miss.requestFromOwner+1]=req end
    end
    if sl.status=="decompile_unavailable" then M1("source_client_unreadable","Executor khong co decompile; khong doc duoc source client","Source LocalScript/ModuleScript lien quan (xuat tu Studio)") end
    if (sl.serverScriptsSkipped or 0)>0 then M1("server_scripts_not_readable",tostring(sl.serverScriptsSkipped).." Script server khong replicate xuong client","Source Script server xu ly cac Remote liet ke ben duoi") end
    if (sl.truncatedByCap or 0)>0 then M1("source_truncated",tostring(sl.truncatedByCap).." script bi cat do gioi han dung luong") end
    if sl.status=="partial_time_budget" then M1("source_time_budget","Het ngan sach thoi gian doc source; chua doc het script") end
    if tostring(comm.status):find("limited_no_client_to_server_hook") then M1("no_outgoing_hook","Khong ghi duoc client->server (thieu hookmetamethod)") end
    if snap.unifiedReport and snap.unifiedReport.inputStatus=="not_provided" then M1("qa_input_missing","Chua co file QA input",tostring(snap.unifiedReport.inputFilename).." (do chu du an cung cap, neu muon xac minh)") end
    if snap.remoteInventory and (snap.remoteInventory.itemsOmitted or 0)>0 then M1("inventory_truncated",tostring(snap.remoteInventory.itemsOmitted).." Remote khong xuat chi tiet") end
    if snap.streamingEnabled then M1("streaming_partial","StreamingEnabled: vung chua tai khong quan sat duoc") end
    local noObs={}
    for _,it in ipairs(inv) do
        if it.direction=="not_observed" and #noObs<10 and it.className~="BindableEvent" and it.className~="BindableFunction" then noObs[#noObs+1]=it.path end
    end
    if #noObs>0 then
        miss.requestFromOwner[#miss.requestFromOwner+1]="Source server handler (va API schema) cua cac Remote chua quan sat: "..table.concat(noObs,"; ")
        M1("remotes_not_observed","Mot so Remote chua thay game goi trong phien quet; chua the ket luan cach hoat dong")
    end
    miss.note="Duong dan Remote o tren la duong dan that trong game; khong co duong dan nao duoc suy doan."
    local readiness={
        status="computed",
        gradeNotes={A="Khong gan tu dong: can QA declaration + quy tac server da xac minh",B="Co ket qua quan sat thay doi trang thai + hang so/dieu kien/cong thuc tu source; can xac minh them",C="Da quan sat goi Remote hoac co source+remote lien quan nhung chua hieu logic",D="Chi co ten/cau truc",E="Khong du du lieu hoac khong truy cap duoc"},
        gradeCounts=gradeCounts,
        perSystem=(function() local t={};for _,m in ipairs(list) do t[#t+1]={system=m.system,grade=m.readiness,status=m.status} end;return t end)(),
    }
    return {
        mechanisms={schema="RUM_MECHANISMS_V1",categoriesTotal=#CATS,detectable=#CATS-1,detected=#list,omittedByCap=omitted,
            weakSignalsNotListed=weak,recordNameHitsTotal=nameOnly,items=list,
            statusLegend="Verified (chi khi chu du an xac nhan) / Observed / Partial / Inferred / Missing / Unavailable",
            note="Ten trung khoa chi la goi y. GameSpecific khong nhan dien tu dong."},
        readiness=readiness,missing=miss,genre=genre}
end
return M
end)()

-- ======================= UI: TAB "7 LOP" + NUT CAU HINH =======================
renderLayers=function()
    if closed or not layersOpen then return end
    for _,obj in ipairs(layersFrame:GetChildren()) do if obj:IsA("GuiObject") then obj:Destroy() end end
    local snap=histories[selectedIndex]
    local layers
    if snap and not snap.basicDiagnostics then
        pcall(V7.refresh,snap)
        layers=snap.layers and snap.layers.layers
    end
    local nModes=0
    if layers and snap.modes and type(snap.modes.modes)=="table" then
        local merged={}
        for _,k in ipairs({"static","dynamic","gameRules"}) do
            local m=snap.modes.modes[k]
            if m then merged[#merged+1]=m;nModes=nModes+1 end
        end
        for _,l in ipairs(layers) do merged[#merged+1]=l end
        layers=merged
    end
    if not layers then
        textLabel(layersFrame,("Chua co lan quet. Bam QUET GAME. Remote dang ghi: %d su kien · %s"):format(#V7.comm.events,tostring(V7.comm.hook)),
            UDim2.fromOffset(0,0),UDim2.new(1,-8,0,60),{TextColor3=PALETTE.muted,TextWrapped=true,TextTruncate=Enum.TextTruncate.None})
        return
    end
    for i,L in ipairs(layers) do
        local lines={}
        for _,e in ipairs(L.evidence or {}) do lines[#lines+1]={"+ "..e,PALETTE.text} end
        for _,m in ipairs(L.missing or {}) do lines[#lines+1]={"! "..m,PALETTE.amber} end
        local card=create("Frame",layersFrame,{Size=UDim2.new(1,-2,0,62+#lines*16),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=i})
        corner(card,8)
        create("UIStroke",card,{Color=PALETTE.border,Thickness=1})
        local tint=L.coveragePct>=70 and PALETTE.green or (L.coveragePct>=30 and PALETTE.amber or PALETTE.red)
        textLabel(card,(L.isMode and L.name or ("%d. %s"):format(i-nModes,L.name)),UDim2.fromOffset(10,5),UDim2.new(1,-90,0,20),{Font=Enum.Font.GothamBold,TextSize=13})
        textLabel(card,("%.0f%%"):format(L.coveragePct),UDim2.new(1,-74,0,5),UDim2.fromOffset(64,20),{Font=Enum.Font.GothamBold,TextSize=13,TextColor3=tint,TextXAlignment=Enum.TextXAlignment.Right})
        textLabel(card,L.goal,UDim2.fromOffset(10,24),UDim2.new(1,-20,0,16),{TextSize=10,TextColor3=PALETTE.muted})
        local tr=create("Frame",card,{Position=UDim2.fromOffset(10,43),Size=UDim2.new(1,-20,0,6),BackgroundColor3=PALETTE.border,BorderSizePixel=0})
        corner(tr,3)
        local fill=create("Frame",tr,{Size=UDim2.fromScale(math.clamp(L.coveragePct/100,0,1),1),BackgroundColor3=tint,BorderSizePixel=0})
        corner(fill,3)
        for j,ln in ipairs(lines) do
            textLabel(card,ln[1],UDim2.fromOffset(10,54+(j-1)*16),UDim2.new(1,-20,0,16),{TextSize=10,TextColor3=ln[2]})
        end
    end
end
do
    on(srcBtn.MouseButton1Click,function()
        if busy or closed then return end
        V7.sourceMode=(V7.sourceMode=="full") and "summary" or "full"
        srcBtn.Text="SRC: "..V7.sourceMode:upper()
        updateStatus(V7.sourceMode=="full" and "SRC FULL: luu ca noi dung source (gioi han dung luong) lan quet sau." or "SRC SUMMARY: chi luu phan tich, khong luu noi dung source.")
    end)
    UIX.incBtn.Text=RUM.Config.ns.scanner.incremental and "QUÉT: INCR" or "QUÉT: FULL"
    on(UIX.incBtn.MouseButton1Click,function()
        if busy or closed then return end
        local c=RUM.Config.ns.scanner
        c.incremental=not c.incremental
        RUM.Scanner.inc=nil
        UIX.incBtn.Text=c.incremental and "QUÉT: INCR" or "QUÉT: FULL"
        updateStatus(c.incremental and ("QUÉT TĂNG DẦN: lần quét tới là quét đầy đủ để lập mốc, rồi dùng lại thuộc tính đối tượng ổn định; quét đầy đủ lại mỗi %d lần."):format(c.fullEvery) or "QUÉT ĐẦY ĐỦ: đọc lại mọi thuộc tính ở mỗi lần quét.")
    end)
    local WIN_STEPS={{30,3000},{60,4500},{120,6000},{300,9000}}
    local winIndex=1
    on(winBtn.MouseButton1Click,function()
        if busy or closed then return end
        winIndex=winIndex%#WIN_STEPS+1
        EVENT_WINDOW_SECONDS=WIN_STEPS[winIndex][1]
        EVENT_MAX=WIN_STEPS[winIndex][2]
        winBtn.Text=("GHI: %ds"):format(EVENT_WINDOW_SECONDS)
        updateStatus(("Cua so ghi su kien lan quet sau: %d giay (toi da %d su kien)."):format(EVENT_WINDOW_SECONDS,EVENT_MAX))
    end)
end
task.spawn(function()
    while not closed do
        if layersOpen then pcall(renderLayers) end
        task.wait(2)
    end
end)
V7.start()

