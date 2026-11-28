local screen=create("ScreenGui",playerGui,{
    Name="RUM_GameScanner_OneFile",ResetOnSpawn=false,
    IgnoreGuiInset=false,DisplayOrder=1000,ZIndexBehavior=Enum.ZIndexBehavior.Sibling,
})
local cam=workspace.CurrentCamera
local main=create("Frame",screen,{
    Name="Main",AnchorPoint=Vector2.new(.5,.5),Position=UDim2.fromScale(.5,.5),
    Size=UDim2.fromOffset(620,530),BackgroundColor3=PALETTE.bg,
    BorderSizePixel=0,Active=true,
})
corner(main,14)
create("UIStroke",main,{Color=PALETTE.border,Thickness=1})
local scale=create("UIScale",main,{Scale=1})
local function fitWindow()
    local view=(workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize) or Vector2.new(800,600)
    scale.Scale=math.max(0.2,math.min(1,(view.X-20)/620,(view.Y-64)/530))
end
fitWindow()
local header=create("Frame",main,{
    Name="Header",Size=UDim2.new(1,0,0,60),BackgroundTransparency=1,Active=true,
})
local brand=create("Frame",header,{Position=UDim2.fromOffset(16,15),Size=UDim2.fromOffset(33,33),BackgroundColor3=PALETTE.greenDark,BorderSizePixel=0})
corner(brand,9)
textLabel(brand,"R",UDim2.fromScale(0,0),UDim2.fromScale(1,1),{TextSize=20,Font=Enum.Font.GothamBold,TextXAlignment=Enum.TextXAlignment.Center})
textLabel(header,"RUM / Gameplay Scanner",UDim2.fromOffset(60,11),UDim2.new(1,-260,0,25),{Font=Enum.Font.GothamBold,TextSize=19})
textLabel(header,"RUM  /  Scanner Core  /  SCAN · REC · EXPORT",UDim2.fromOffset(61,35),UDim2.new(1,-260,0,17),{TextSize=11,TextColor3=PALETTE.muted})
local closeBtn=button(header,"×",UDim2.new(1,-46,0,16),UDim2.fromOffset(30,30),PALETTE.subpanel)
closeBtn.TextSize=20
local scanPanel=create("Frame",main,{Position=UDim2.fromOffset(16,64),Size=UDim2.new(1,-32,0,64),BackgroundColor3=PALETTE.panel,BorderSizePixel=0})
corner(scanPanel,10)
create("UIStroke",scanPanel,{Color=PALETTE.border,Thickness=1})
local summary=textLabel(scanPanel,"Chưa có dữ liệu",UDim2.fromOffset(12,8),UDim2.new(1,-500,0,24),{TextSize=15,TextColor3=PALETTE.green,Font=Enum.Font.GothamBold})
local subtitle=textLabel(scanPanel,"Đang chuẩn bị phiên quét",UDim2.fromOffset(13,34),UDim2.new(1,-500,0,17),{TextSize=10,TextColor3=PALETTE.muted})
local scanBtn=button(scanPanel,"SCAN",UDim2.new(1,-296,0,12),UDim2.fromOffset(104,40),PALETTE.greenDark)
scanBtn.TextSize=13
-- ===== V10 UNIFIED: giao dien 5 khu vuc =====
--  Scanner | Analysis | AI Center | Function Center | System
local AREAS={
    {id="scanner",label="SCANNER",x=16,w=150,subs={{"history","LỊCH SỬ"},{"layers","7 LỚP"},{"v9","12 HỆ THỐNG"},{"deep","CƠ CHẾ"},{"obs","QUAN SÁT"}}},
    {id="ai",label="AI",x=170,w=150,subs={{"v10","QUY TRÌNH · AI"},{"fn","CHỨC NĂNG QA"}}},
    {id="settings",label="⚙ Cài đặt",x=424,w=86,subs={{"sys","CẤU HÌNH · LƯU TRỮ"},{"selftest","TỰ KIỂM TRA"}}},
    {id="debug",label="Debug",x=514,w=90,subs={{"debug","LOG"}}},
}
local navBtns,subBtns={},{}
for i,a in ipairs(AREAS) do
    local b=button(main,a.label,UDim2.fromOffset(a.x,140),UDim2.fromOffset(a.w,28),PALETTE.panel)
    b.TextSize=11
    b.Name="Nav_"..a.id
    navBtns[a.id]=b
end
for i=1,5 do
    local b=button(main,"",UDim2.fromOffset(16+(i-1)*148,172),UDim2.fromOffset(144,24),PALETTE.panel)
    b.TextSize=10
    b.Visible=false
    subBtns[i]=b
end
local debugTab=navBtns.debug
local srcBtn=button(main,"SRC: FULL",UDim2.fromOffset(330,172),UDim2.fromOffset(92,24),PALETTE.blue)
local winBtn=button(main,"GHI: 30s",UDim2.fromOffset(426,172),UDim2.fromOffset(92,24),PALETTE.blue)
local pauseBtn=button(scanPanel,"TẠM DỪNG",UDim2.new(1,-384,0,12),UDim2.fromOffset(84,40),PALETTE.blue)
pauseBtn.TextSize=10
local function makeList(name)
    local f=create("ScrollingFrame",main,{Name=name,Position=UDim2.fromOffset(16,204),Size=UDim2.new(1,-32,1,-267),BackgroundColor3=PALETTE.panel,BorderSizePixel=0,ScrollBarThickness=4,ScrollBarImageColor3=PALETTE.green,AutomaticCanvasSize=Enum.AutomaticSize.Y,CanvasSize=UDim2.fromOffset(0,0),ScrollingDirection=Enum.ScrollingDirection.Y})
    corner(f,9)
    create("UIPadding",f,{PaddingTop=UDim.new(0,7),PaddingBottom=UDim.new(0,7),PaddingLeft=UDim.new(0,7),PaddingRight=UDim.new(0,9)})
    create("UIListLayout",f,{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,7)})
    return f
end
local historyFrame=makeList("ScanHistory")
local debugFrame=makeList("DebugLog")
debugFrame.Visible=false
local layersFrame=makeList("LayersPanel")
layersFrame.Visible=false
local layersOpen=false
local renderLayers
local v9Frame=makeList("V9Panel")
v9Frame.Visible=false
local v9Open=false
local renderV9
local fnFrame=makeList("FunctionPanel")
fnFrame.Visible=false
local sysFrame=makeList("SystemPanel")
sysFrame.Visible=false
local deepFrame=makeList("DeepPanel")
deepFrame.Visible=false
local testFrame=makeList("SelfTestPanel")
testFrame.Visible=false
local UIX={mode="history",render={},subModes={}}
UIX.incBtn=button(main,"QUÉT: FULL",UDim2.fromOffset(522,172),UDim2.fromOffset(82,24),PALETTE.blue)
UIX.incBtn.TextSize=9
UIX.incBtn.Visible=false
UIX.obsFrame=makeList("ObsPanel")
UIX.obsFrame.Visible=false
local v10Frame=makeList("V10Panel")
v10Frame.Visible=false
local v10Open=false
local renderV10
local status=textLabel(main,"Sẵn sàng",UDim2.new(0,16,1,-48),UDim2.new(1,-32,0,28),{TextColor3=PALETTE.muted,TextSize=11,TextWrapped=true,TextTruncate=Enum.TextTruncate.None})
local track=create("Frame",main,{Position=UDim2.new(0,16,1,-13),Size=UDim2.new(1,-32,0,3),BackgroundColor3=PALETTE.border,BorderSizePixel=0})
corner(track,3)
local progress=create("Frame",track,{Size=UDim2.fromScale(0,1),BackgroundColor3=PALETTE.green,BorderSizePixel=0})
corner(progress,3)
local function setProgress(done,total)
    progress.Size=UDim2.fromScale(total>0 and math.clamp(done/total,0,1) or 0,1)
end

-- Scan history belongs to this execution and retains up to 3 complete snapshots.
-- Keeping a bounded number prevents unlimited memory growth in large games.
local histories={}
local exportMode="full"
local selectedIndex=1
local sequence=0
local busy=false
local closed=false
local paused=false
local masterDb
local debugExtra
local connections={}
local activeRecorder=nil
local lastSaved=""
local MAX_HISTORY=RUM.Config.ns.scanner.maxHistory
local HISTORY_RECORD_BUDGET=RUM.Config.ns.scanner.historyRecordBudget
local function on(signal,callback)
    local conn=signal:Connect(callback)
    connections[#connections+1]=conn
    return conn
end
local logs={}
local debugStarted=os.clock()
local issueCount=0
local debugOpen=false
local logSequence=0
local debugLabels={}
local debugPool={}
local debugScrollPending=false
local function renderDebug()
    if not debugOpen or closed then return end
    local firstIndex=math.max(1,#logs-99)
    local first=logs[firstIndex] and logs[firstIndex].id or logSequence+1
    for id,label in pairs(debugLabels) do
        if id<first then
            label.Visible=false
            debugLabels[id]=nil
            debugPool[#debugPool+1]=label
        end
    end
    for i=firstIndex,#logs do
        local entry=logs[i]
        if not debugLabels[entry.id] then
            local tint=entry.level=="ERROR" and PALETTE.red or entry.level=="WARN" and PALETTE.amber or PALETTE.green
            local label=table.remove(debugPool)
            if not label then
                label=textLabel(debugFrame,"",UDim2.fromOffset(0,0),UDim2.new(1,-5,0,24),{TextSize=12,TextWrapped=true,TextTruncate=Enum.TextTruncate.None,AutomaticSize=Enum.AutomaticSize.Y})
            end
            label.Text=entry.time..("  +%.2fs"):format(entry.elapsed).."  ["..entry.level.."]  "..entry.message
            label.TextColor3=tint
            label.LayoutOrder=entry.id
            label.Visible=true
            debugLabels[entry.id]=label
        end
    end
    if not debugScrollPending then
        debugScrollPending=true
        task.defer(function()
            debugScrollPending=false
            if debugOpen and not closed then debugFrame.CanvasPosition=Vector2.new(0,math.max(0,debugFrame.AbsoluteCanvasSize.Y-debugFrame.AbsoluteWindowSize.Y)) end
        end)
    end
end
local function log(level,message)
    logSequence=logSequence+1
    logs[#logs+1]={id=logSequence,time=os.date("%H:%M:%S"),elapsed=os.clock()-debugStarted,level=level,message=tostring(message):sub(1,3000)}
    if #logs>500 then table.remove(logs,1) end
    if level=="ERROR" or level=="WARN" then issueCount=issueCount+1 end
    debugTab.Text="Debug  ·  "..issueCount
    debugTab.TextColor3=issueCount>0 and PALETTE.amber or PALETTE.text
    renderDebug()
end
local debugExportBtn=button(main,"XUẤT DEBUG",UDim2.fromOffset(500,172),UDim2.fromOffset(104,24),PALETTE.blue)
debugExportBtn.TextSize=10
debugExportBtn.Visible=false
local MODE_AREA={history="scanner",layers="scanner",v9="scanner",deep="scanner",obs="scanner",v10="ai",fn="ai",sys="settings",selftest="settings",debug="debug"}
local lastSub={}
local function selectTab(mode)
    if not MODE_AREA[mode] then mode="history" end
    local areaId=MODE_AREA[mode]
    UIX.mode=mode
    lastSub[areaId]=mode
    debugOpen=(mode=="debug")
    layersOpen=(mode=="layers")
    v9Open=(mode=="v9")
    v10Open=(mode=="v10")
    local frames={history=historyFrame,layers=layersFrame,v9=v9Frame,v10=v10Frame,fn=fnFrame,debug=debugFrame,sys=sysFrame,selftest=testFrame,deep=deepFrame,obs=UIX.obsFrame}
    for m,f in pairs(frames) do f.Visible=(m==mode) end
    for id,b in pairs(navBtns) do b.BackgroundColor3=(id==areaId) and PALETTE.subpanel or PALETTE.panel end
    local area
    for _,a in ipairs(AREAS) do if a.id==areaId then area=a end end
    local nSubs=area and #area.subs or 0
    local subW=nSubs>=5 and 114 or 144
    for i,b in ipairs(subBtns) do
        local s=area and area.subs[i]
        if s and #area.subs>1 then
            b.Position=UDim2.fromOffset(16+(i-1)*(subW+4),172)
            b.Size=UDim2.fromOffset(subW,24)
            b.Visible=true;b.Text=s[2]
            b.BackgroundColor3=(s[1]==mode) and PALETTE.subpanel or PALETTE.panel
            UIX.subModes[i]=s[1]
        else
            b.Visible=false;UIX.subModes[i]=nil
        end
    end
    srcBtn.Visible=(areaId=="settings")
    UIX.incBtn.Visible=(areaId=="settings")
    winBtn.Visible=(areaId=="settings")
    debugExportBtn.Visible=(mode=="debug")
    if debugOpen then renderDebug() end
    if layersOpen and renderLayers then renderLayers() end
    if v9Open and renderV9 then pcall(renderV9) end
    if v10Open and renderV10 then pcall(renderV10) end
    local r=UIX.render[mode]
    if r then pcall(r) end
end
for _,a in ipairs(AREAS) do
    on(navBtns[a.id].MouseButton1Click,function() selectTab(lastSub[a.id] or a.subs[1][1]) end)
end
for i,b in ipairs(subBtns) do
    on(b.MouseButton1Click,function()
        local m=UIX.subModes[i]
        if m then selectTab(m) end
    end)
end
if cam then on(cam:GetPropertyChangedSignal("ViewportSize"),fitWindow) end
local function updateStatus(message,isError)
    if closed then return end
    status.Text=tostring(message)
    status.TextColor3=isError and PALETTE.red or PALETTE.muted
end
-- Scanner diagnostics only. No global game console, input capture or external tool inspection.
local function scannerTrace(err)
    local msg=tostring(err)
    if type(debug)=="table" and type(debug.traceback)=="function" then
        local ok,trace=pcall(debug.traceback,msg,2)
        if ok and type(trace)=="string" then return trace end
    end
    return msg
end
local function formatDebugReport()
    local lines={"RUM V11 (loi V10.9) DEBUG (Luau compile: NOT TESTED; executor runtime: NOT TESTED)", "UTC: "..os.date("!%Y-%m-%dT%H:%M:%SZ"),
        ("Retained logs: %d / %d; trimmed: %d"):format(#logs,logSequence,math.max(0,logSequence-#logs)),
        ("State: busy=%s; scans=%d; export=%s; issues=%d"):format(tostring(busy),sequence,exportMode,issueCount),
        "External tools embedded: none; published diagnostic input only.",
        "Review error text for personal identifiers before sharing.",""}
    if debugExtra then
        local okE,extra=pcall(debugExtra)
        if okE and type(extra)=="table" then for _,l in ipairs(extra) do lines[#lines+1]=l end end
    end
    for _,entry in ipairs(logs) do
        lines[#lines+1]=("%05d %s +%.3fs [%s] %s"):format(entry.id,entry.time,entry.elapsed,entry.level,entry.message:gsub("[%z\1-\8\11-\12\14-\31]","?"))
    end
    lines[#lines+1]="END OF DEBUG"
    return table.concat(lines,"\n").."\n"
end
local function exportDebugFile()
    if closed then return false,"đã đóng" end
    if not RUM.Storage.caps().write then log("ERROR","Debug export: file writing unavailable");return false,"không có writefile" end
    local filename=("RUM_DEBUG_%s_%d.txt"):format(os.date("!%Y%m%d_%H%M%S"),math.floor(os.clock()*1000))
    local data=formatDebugReport()
    local ok,err=RUM.Storage.write(filename,data,{verify=true})
    if ok then
        log("INFO","Debug file saved: "..filename)
        updateStatus("Debug: "..filename)
        RUM.Scanner.stats.filesOk=RUM.Scanner.stats.filesOk+1
        return true,filename
    end
    log("ERROR","Debug export: "..tostring(err))
    updateStatus("Không xuất được Debug.",true)
    return false,tostring(err)
end
on(debugExportBtn.MouseButton1Click,function() exportDebugFile() end)
RUM.Scanner.exporter("debug","Debug log (chẩn đoán)",exportDebugFile,false,60)
local function cleanup()
    if closed then return end
    closed=true
    pcall(RUM.State.saveAll,"close")
    if activeRecorder then pcall(activeRecorder.stop) end
    for _,conn in ipairs(connections) do pcall(function() conn:Disconnect() end) end
    pcall(function() screen:Destroy() end)
    histories={}
    pcall(function()
        if type(getgenv)=="function" and getgenv().RUMScannerOneFileClose==cleanup then
            getgenv().RUMScannerOneFileClose=nil
        end
    end)
end
pcall(function()
    if type(getgenv)=="function" then getgenv().RUMScannerOneFileClose=cleanup end
end)
on(closeBtn.MouseButton1Click,cleanup)

