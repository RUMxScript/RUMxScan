-- ======================= V9 UI: TAB "V9 · 12" =======================
do
    local COLORS={ok=PALETTE.green,warn=PALETTE.amber,bad=PALETTE.red,text=PALETTE.text,muted=PALETTE.muted}
    local ctrl=create("Frame",v9Frame,{Name="V9Controls",Size=UDim2.new(1,-2,0,92),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=0})
    corner(ctrl,8)
    create("UIStroke",ctrl,{Color=PALETTE.border,Thickness=1})
    local function box(placeholder,pos,size)
        local b=create("TextBox",ctrl,{PlaceholderText=placeholder,Text="",ClearTextOnFocus=false,Position=pos,Size=size,BackgroundColor3=PALETTE.panel,
            BorderSizePixel=0,TextColor3=PALETTE.text,PlaceholderColor3=PALETTE.muted,Font=Enum.Font.Gotham,TextSize=12,TextXAlignment=Enum.TextXAlignment.Left,ClipsDescendants=true})
        corner(b,6)
        create("UIPadding",b,{PaddingLeft=UDim.new(0,8)})
        return b
    end
    local nameBox=box("Tên phiên playtest (dùng khi bấm ● REC)",UDim2.fromOffset(8,8),UDim2.new(.5,-12,0,30))
    local noteBox=box("Nhãn mốc / tên pha",UDim2.new(.5,4,0,8),UDim2.new(.5,-12,0,30))
    V9.sessionNameProvider=function() return nameBox.Text end
    local labels={"◆ MỐC","▶ PHA MỚI","NẠP SPEC","SPEC MẪU","PHÂN TÍCH","AI REPORT"}
    local btns={}
    for i,t in ipairs(labels) do
        local b=button(ctrl,t,UDim2.new((i-1)/6,i==1 and 8 or 4,0,46),UDim2.new(1/6,-8,0,36),i>=5 and PALETTE.greenDark or PALETTE.blue)
        b.TextSize=11
        btns[i]=b
    end
    local function lineColor(c) return COLORS[c] or PALETTE.text end
    renderV9=function()
        if closed or not v9Open then return end
        for _,obj in ipairs(v9Frame:GetChildren()) do
            if obj:IsA("GuiObject") and obj.Name=="V9Card" then obj:Destroy() end
        end
        local okC,cards=pcall(V9.summaryCards,masterDb)
        if not okC then
            textLabel(v9Frame,"Lỗi hiển thị V9: "..tostring(cards),UDim2.fromOffset(0,0),UDim2.new(1,-8,0,40),{Name="V9Card",TextColor3=PALETTE.red,LayoutOrder=1,TextWrapped=true})
            return
        end
        for i,cd in ipairs(cards) do
            local lines=cd.lines or {}
            local card=create("Frame",v9Frame,{Name="V9Card",Size=UDim2.new(1,-2,0,30+#lines*16),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=i})
            corner(card,8)
            create("UIStroke",card,{Color=PALETTE.border,Thickness=1})
            textLabel(card,(cd.n>0 and ("%02d. "):format(cd.n) or "")..cd.title,UDim2.fromOffset(10,5),UDim2.new(1,-90,0,20),{Font=Enum.Font.GothamBold,TextSize=13})
            if cd.pct then
                local tint=cd.pct>=70 and PALETTE.green or (cd.pct>=30 and PALETTE.amber or PALETTE.red)
                textLabel(card,("%.0f%%"):format(cd.pct),UDim2.new(1,-74,0,5),UDim2.fromOffset(64,20),{Font=Enum.Font.GothamBold,TextSize=13,TextColor3=tint,TextXAlignment=Enum.TextXAlignment.Right})
            end
            for j,ln in ipairs(lines) do
                textLabel(card,tostring(ln[1]),UDim2.fromOffset(10,26+(j-1)*16),UDim2.new(1,-20,0,16),{TextSize=10,TextColor3=lineColor(ln[2])})
            end
        end
    end
    local function runAnalysis(thenFn)
        if busy or closed then updateStatus("Đang quét/xuất. Chờ xong rồi phân tích.",true);return end
        busy=true
        btns[5].Text="ĐANG CHẠY..."
        updateStatus("V9: đang phân tích 12 hệ thống...")
        task.spawn(function()
            local okA,res=xpcall(function()
                return V9.analyzeAll(masterDb,histories[1],function() task.wait() end,true)
            end,scannerTrace)
            if closed then return end
            busy=false
            btns[5].Text="PHÂN TÍCH"
            if okA then
                log("INFO",("V9: phan tich xong trong %ss (%d goi Remote, %d hop le, %d khoa state)."):format(tostring(res.analysisSeconds),res.basis.callsConsidered,res.basis.validCalls,res.basis.stateKeys))
                pcall(RUM.Bus.emit,"analysis:done",res)
                updateStatus("V9: phân tích xong.")
                if thenFn then thenFn() end
            else
                log("ERROR","V9 analyze: "..tostring(res))
                updateStatus("V9: phân tích lỗi. Xem Debug.",true)
            end
            pcall(renderV9)
        end)
    end
    on(btns[1].MouseButton1Click,function()
        local ok,msg=V9.ptMarker(noteBox.Text)
        updateStatus(ok and ("Đã đặt mốc: "..msg) or msg,not ok)
        if ok then log("INFO","Moc playtest: "..msg) end
        pcall(renderV9)
    end)
    on(btns[2].MouseButton1Click,function()
        local ok,msg=V9.ptPhase(noteBox.Text)
        updateStatus(ok and ("Pha mới: "..msg) or msg,not ok)
        if ok then log("INFO","Pha playtest: "..msg) end
        pcall(renderV9)
    end)
    on(btns[3].MouseButton1Click,function()
        local sp=V9.loadSpec()
        local msg=sp.status=="ok" and ("Spec: %s (%d hệ thống, %d máy trạng thái, %d rule)."):format(sp.filename,sp.counts.systems,sp.counts.stateMachines,sp.counts.rules)
            or ("Spec: %s (%s)."):format(tostring(sp.status),tostring(sp.filename))
        log(sp.status=="ok" and "INFO" or "WARN",msg)
        updateStatus(msg,sp.status~="ok" and sp.status~="no_spec_file")
        pcall(renderV9)
    end)
    on(btns[4].MouseButton1Click,function()
        local ok,res=V9.writeSpecExample()
        updateStatus(ok and ("Đã ghi "..res..". Sửa rồi đổi tên thành RUM_Spec_"..tostring(game.PlaceId)..".json") or ("Không ghi được spec mẫu: "..tostring(res)),not ok)
    end)
    on(btns[5].MouseButton1Click,function() runAnalysis(nil) end)
    on(btns[6].MouseButton1Click,function()
        local function write()
            local okW,ok,file,bytes=pcall(V9.writeAIReport,masterDb,histories[1])
            if okW and ok then
                lastSaved=file
                log("INFO",("AI report: %s (%d bytes)"):format(file,bytes or 0))
                updateStatus("Đã ghi AI report: "..file)
            else
                log("ERROR","AI report: "..tostring(okW and file or ok))
                updateStatus("Không ghi được AI report. Xem Debug.",true)
            end
        end
        if V9.last then write() else runAnalysis(write) end
    end)
    local function reportExport(ext)
        return function()
            if busy or closed then return false,"đang bận" end
            if #masterDb.scans==0 then return false,"chưa có dữ liệu (bấm SCAN)" end
            if not (V9.last and V9.last.unified) then
                busy=true
                local okA,errA=xpcall(function() return V9.analyzeAll(masterDb,histories[1],function() task.wait() end) end,scannerTrace)
                busy=false
                if not okA then return false,tostring(errA) end
            end
            local u=V9.last and V9.last.unified
            if not u or u.schema==nil then return false,"chưa có báo cáo thống nhất" end
            local ai=V10 and V10.knowledge and V10.knowledge.latest
            local text
            if ext=="md" then text=RUM.Unify.toMarkdown(u,ai) else text=RUM.Util.jenc(RUM.Unify.merge(u,ai)) end
            if not text then return false,"mã hóa lỗi" end
            local name=("RUM_REPORT_%s_%s.%s"):format(tostring(game.PlaceId),tostring(V7.sessionId),ext)
            local ok,err=RUM.Storage.write(name,text,{verify=true})
            if not ok then return false,tostring(err) end
            lastSaved=name;RUM.Scanner.stats.filesOk=RUM.Scanner.stats.filesOk+1
            return true,name
        end
    end
    RUM.Scanner.exporter("report_md","Báo cáo thống nhất theo cơ chế — Markdown",reportExport("md"),true,15)
    RUM.Scanner.exporter("report_json","Báo cáo thống nhất theo cơ chế — JSON",reportExport("json"),false,16)
    RUM.Scanner.exporter("ai_report","Báo cáo phân tích cho AI (.md + .json)",function()
        if busy or closed then return false,"đang bận" end
        if #masterDb.scans==0 then return false,"chưa có dữ liệu (bấm SCAN)" end
        if not V9.last then
            busy=true
            local okA,errA=xpcall(function() return V9.analyzeAll(masterDb,histories[1],function() task.wait() end) end,scannerTrace)
            busy=false
            if not okA then return false,tostring(errA) end
        end
        local okW,ok,file=pcall(V9.writeAIReport,masterDb,histories[1])
        if okW and ok then lastSaved=file;RUM.Scanner.stats.filesOk=RUM.Scanner.stats.filesOk+1;return true,tostring(file) end
        return false,tostring(okW and file or ok)
    end,true,40)
    task.spawn(function()
        while not closed do
            if v9Open then pcall(renderV9) end
            task.wait(3)
        end
    end)
    pcall(V9.loadSpec)
end


-- ======================= V10 UI: TAB "AI · V10" (chi goi V10.*, khong chua logic nghiep vu) =======================
if V10 then
local okV10ui,errV10ui=pcall(function()
    local STC={done=PALETTE.green,ready=PALETTE.text,action_needed=PALETTE.amber,waiting_ai=PALETTE.amber,waiting_reply=PALETTE.amber,blocked=PALETTE.muted,todo=PALETTE.red}
    local SYM={done="✓",ready="▶",action_needed="⚠",waiting_ai="…",waiting_reply="…",blocked="–",todo="○"}
    local ROLE_LABEL={analyst="AI 01 Analyst",developer="AI 02 Developer",reviewer="AI 03 Reviewer"}
    local PROV_LABEL={gemini="Gemini",groq="Groq",openrouter="OpenRouter"}
    local autoOn=false
    local running=false
    local msgLabel,autoBtn,modeBtn
    local function clipText(s,n) s=tostring(s or "");if #s>n then return s:sub(1,n-1).."…" end;return s end
    local function ctx() return {V9=V9,db=masterDb,snap=histories[1],scans=#histories,yield=function() task.wait() end} end
    V10.log=function(level,msg) log(level,"V10: "..tostring(msg)) end

    local function setMsg(text,isErr)
        text=tostring(text)
        if msgLabel then msgLabel.Text=text;msgLabel.TextColor3=isErr and PALETTE.red or PALETTE.muted end
        updateStatus(text,isErr)
    end
    local function act(fn)
        local ok,err=xpcall(fn,scannerTrace)
        if not ok then
            log("ERROR","V10: "..tostring(err))
            setMsg("V10 lỗi: xem tab Debug.",true)
        end
        pcall(renderV10)
    end

    -- ---- khung API key ----
    local keyFrame=create("Frame",v10Frame,{Name="V10Keys",Size=UDim2.new(1,-2,0,128),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=0})
    corner(keyFrame,8)
    create("UIStroke",keyFrame,{Color=PALETTE.border,Thickness=1})
    textLabel(keyFrame,"API KEY — lưu vào RUM_V10_keys.json (ngoài source; bị che khỏi log, state và mọi file xuất)",UDim2.fromOffset(10,5),UDim2.new(1,-20,0,18),{Font=Enum.Font.GothamBold,TextSize=11})
    local function textBox(parent,placeholder,pos,size)
        local b=create("TextBox",parent,{PlaceholderText=placeholder,Text="",ClearTextOnFocus=false,Position=pos,Size=size,BackgroundColor3=PALETTE.panel,
            BorderSizePixel=0,TextColor3=PALETTE.text,PlaceholderColor3=PALETTE.muted,Font=Enum.Font.Gotham,TextSize=11,TextXAlignment=Enum.TextXAlignment.Left,ClipsDescendants=true})
        corner(b,6)
        create("UIPadding",b,{PaddingLeft=UDim.new(0,8)})
        return b
    end
    local keyBoxes={}
    for i,p in ipairs(V10.PROVIDERS) do
        local y=28+(i-1)*32
        textLabel(keyFrame,PROV_LABEL[p],UDim2.fromOffset(10,y),UDim2.fromOffset(76,26),{Font=Enum.Font.GothamBold,TextSize=11})
        local box=textBox(keyFrame,V10.maskedKey(p),UDim2.fromOffset(88,y),UDim2.new(1,-(88+8+56+48+14),0,26))
        keyBoxes[p]=box
        local save=button(keyFrame,"LƯU",UDim2.new(1,-(56+48+8),0,y),UDim2.fromOffset(52,26),PALETTE.greenDark)
        local del=button(keyFrame,"XOÁ",UDim2.new(1,-(48+8),0,y),UDim2.fromOffset(44,26),PALETTE.blue)
        save.TextSize=11;del.TextSize=11
        on(save.MouseButton1Click,function()
            act(function()
                local ok,res=V10.setKey(p,box.Text)
                if ok then
                    box.Text="";box.PlaceholderText=V10.maskedKey(p)
                    setMsg(PROV_LABEL[p]..": "..(res=="saved" and "đã lưu key, lần sau tự đọc lại." or tostring(res)),res~="saved")
                else
                    setMsg(PROV_LABEL[p]..": không lưu được ("..tostring(res)..").",true)
                end
            end)
        end)
        on(del.MouseButton1Click,function()
            act(function()
                V10.clearKey(p)
                box.Text="";box.PlaceholderText=V10.maskedKey(p)
                setMsg(PROV_LABEL[p]..": đã xoá key.")
            end)
        end)
    end

    -- ---- khung dieu khien AI Center ----
    local ctrl=create("Frame",v10Frame,{Name="V10Controls",Size=UDim2.new(1,-2,0,134),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=1})
    corner(ctrl,8)
    create("UIStroke",ctrl,{Color=PALETTE.border,Thickness=1})
    local function ctlBtn(idx,row,text,color)
        local b=button(ctrl,text,UDim2.new((idx-1)/4,idx==1 and 8 or 4,0,8+(row-1)*42),UDim2.new(1/4,-8,0,36),color or PALETTE.blue)
        b.TextSize=10
        return b
    end
    local runBtn=ctlBtn(1,1,"▶ CHẠY BƯỚC TIẾP",PALETTE.greenDark)
    autoBtn=ctlBtn(2,1,"⟳ TỰ ĐỘNG: TẮT")
    modeBtn=ctlBtn(3,1,"MODE: "..string.upper(V10.config.mode))
    local ingestBtn=ctlBtn(4,1,"NHẬN PHẢN HỒI")
    local cfgBtn=ctlBtn(1,2,"LƯU CẤU HÌNH")
    local resetBtn=ctlBtn(2,2,"RESET NGÂN SÁCH")
    local cancelBtn=ctlBtn(3,2,"HỦY CHỜ")
    local saveBtn=ctlBtn(4,2,"LƯU TIẾN ĐỘ")
    msgLabel=textLabel(ctrl,"Sẵn sàng. Scanner chạy độc lập; RUM xử lý trước, AI chỉ bổ sung khi có nhiệm vụ.",UDim2.fromOffset(10,94),UDim2.new(1,-20,0,36),{TextSize=10,TextColor3=PALETTE.muted,TextWrapped=true,TextTruncate=Enum.TextTruncate.None,TextYAlignment=Enum.TextYAlignment.Top})

    -- ---- khung dieu khien Function Center ----
    local fnCtrl=create("Frame",fnFrame,{Name="FnControls",Size=UDim2.new(1,-2,0,92),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=1})
    corner(fnCtrl,8)
    create("UIStroke",fnCtrl,{Color=PALETTE.border,Thickness=1})
    local noteBox=textBox(fnCtrl,"Ghi chú lỗi runtime (dùng khi bấm FAIL ở file ứng viên)",UDim2.fromOffset(8,8),UDim2.new(1,-16,0,28))
    local function fnBtn(idx,text,color)
        local b=button(fnCtrl,text,UDim2.new((idx-1)/4,idx==1 and 8 or 4,0,46),UDim2.new(1/4,-8,0,36),color or PALETTE.blue)
        b.TextSize=10
        return b
    end
    local fnRunBtn=fnBtn(1,"▶ TIẾP TỤC QUY TRÌNH",PALETTE.greenDark)
    local authBtn=fnBtn(2,"CẤP QUYỀN MẪU")
    local testBtn=fnBtn(3,"KIỂM THỬ TĨNH")
    local expAllBtn=fnBtn(4,"XUẤT TẤT CẢ PASS")

    local function runOnce()
        if running or closed then return nil end
        if busy then setMsg("Đang quét/xuất. Chờ xong rồi chạy.",true);return nil end
        running=true
        local ok,msg,kind=V10.runNext(ctx())
        running=false
        setMsg(msg,(not ok) and kind=="error")
        log(ok and "INFO" or "WARN","V10 runNext: "..tostring(msg))
        return ok,kind
    end
    local function stopAuto()
        autoOn=false
        autoBtn.Text="⟳ TỰ ĐỘNG: TẮT"
    end
    local function refreshAll()
        pcall(renderV10)
        if UIX.render.fn then pcall(UIX.render.fn) end
    end
    local function runAction()
        task.spawn(function() act(function() runOnce() end);refreshAll() end)
    end
    on(runBtn.MouseButton1Click,runAction)
    on(fnRunBtn.MouseButton1Click,runAction)
    on(autoBtn.MouseButton1Click,function()
        if autoOn then stopAuto();return end
        autoOn=true
        autoBtn.Text="⟳ TỰ ĐỘNG: BẬT"
        task.spawn(function()
            local n=0
            while autoOn and not closed and n<12 do
                n=n+1
                local ok,kind
                local okP=xpcall(function() ok,kind=runOnce() end,scannerTrace)
                refreshAll()
                if not okP or ok~=true or (kind~="ai" and kind~="algo") then break end
                task.wait(1)
            end
            if not closed then stopAuto() end
        end)
    end)
    on(modeBtn.MouseButton1Click,function()
        act(function()
            local nm=V10.config.mode=="auto" and "handoff" or "auto"
            V10.setMode(nm)
            V10.save()
            modeBtn.Text="MODE: "..string.upper(nm)
            setMsg(nm=="handoff" and "Handoff: tool ghi packet ra file, bạn dán vào AI rồi lưu trả lời vào file REPLY." or "Auto: gọi API khi có key; không có key sẽ tự chuyển sang Handoff.")
        end)
    end)
    on(ingestBtn.MouseButton1Click,function()
        act(function()
            local ok,res=V10.ingestReply(ctx())
            setMsg(ok and ("Đã nhận phản hồi: "..tostring(res)) or ("Chưa nhận được phản hồi: "..tostring(res)),not ok and res~="reply_empty" and res~="no_pending_job")
            refreshAll()
        end)
    end)
    on(authBtn.MouseButton1Click,function()
        act(function()
            local ok,err=V10.writeAuthExample()
            setMsg(ok and ("Đã ghi RUM_V10_authorized_example.json. Điền owner, đặt approved=true, đổi tên thành "..V10.AUTHFILE) or ("Không ghi được: "..tostring(err)),not ok)
        end)
    end)
    on(testBtn.MouseButton1Click,function()
        act(function()
            local r=V10.testCandidates()
            setMsg(("Kiểm thử tĩnh: %d file. Đây là lint + biên dịch, CHƯA phải kiểm thử runtime."):format(#r))
            refreshAll()
        end)
    end)
    on(expAllBtn.MouseButton1Click,function()
        act(function()
            local n,failed=0,0
            for name,c in pairs(V10.state.candidates) do
                if c.status=="PASS" then
                    local ok=V10.export(name)
                    if ok then n=n+1 else failed=failed+1 end
                end
            end
            setMsg(("Đã xuất %d file đã nghiệm thu (lỗi %d)."):format(n,failed),failed>0)
            refreshAll()
        end)
    end)
    RUM.Scanner.exporter("qa","Mã QA đã nghiệm thu (Lua không UI)",function()
        local n,failed=0,0
        for name,c in pairs(V10.state.candidates) do
            if c.status=="PASS" then
                local ok=V10.export(name)
                if ok then n=n+1;RUM.Scanner.stats.filesOk=RUM.Scanner.stats.filesOk+1 else failed=failed+1 end
            end
        end
        if n==0 and failed==0 then return false,"chưa có file ứng viên PASS" end
        return failed==0,("%d file xuất, %d lỗi"):format(n,failed)
    end,false,50)
    on(cfgBtn.MouseButton1Click,function()
        act(function()
            local ok,err=RUM.Config.save()
            setMsg(ok and ("Đã ghi "..RUM.Config.file.." (model AI, thứ tự, ngân sách, giới hạn Scanner, chính sách RUM/AI).") or ("Không ghi được: "..tostring(err)),not ok)
        end)
    end)
    on(resetBtn.MouseButton1Click,function()
        act(function() V10.resetUsage();V10.save(true);setMsg("Đã đặt lại bộ đếm ngân sách AI.") end)
    end)
    on(cancelBtn.MouseButton1Click,function()
        act(function() V10.cancelPending();V10.state.aiPending=nil;V10.save(true);setMsg("Đã huỷ nhiệm vụ đang chờ.") end)
    end)
    on(saveBtn.MouseButton1Click,function()
        act(function()
            local ok,err=RUM.State.saveAll("manual")
            setMsg(ok and ("Đã lưu tiến độ: "..RUM.State.file()) or ("Không lưu được: "..tostring(err)),not ok)
        end)
    end)

    -- ---- bo ve dung chung ----
    local function newCards(frame,tag,startOrder)
        for _,obj in ipairs(frame:GetChildren()) do
            if obj:IsA("GuiObject") and obj.Name==tag then obj:Destroy() end
        end
        local order=startOrder
        return function(title,rows)
            order=order+1
            local f=create("Frame",frame,{Name=tag,Size=UDim2.new(1,-2,0,32+#rows*24),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=order})
            corner(f,8)
            create("UIStroke",f,{Color=PALETTE.border,Thickness=1})
            textLabel(f,title,UDim2.fromOffset(10,5),UDim2.new(1,-20,0,20),{Font=Enum.Font.GothamBold,TextSize=13})
            for i,r in ipairs(rows) do
                local y=28+(i-1)*24
                local right=0
                local bts=r.btns or {}
                for j=#bts,1,-1 do
                    local bt=bts[j]
                    local b=button(f,bt.label,UDim2.new(1,-(right+8+bt.w),0,y+1),UDim2.fromOffset(bt.w,20),bt.color or PALETTE.blue)
                    b.TextSize=10
                    b.MouseButton1Click:Connect(function()
                        if not closed then task.spawn(function() act(bt.fn);refreshAll() end) end
                    end)
                    right=right+bt.w+4
                end
                textLabel(f,r.text,UDim2.fromOffset(10,y),UDim2.new(1,-(20+right),0,22),{TextSize=10,TextColor3=r.color or PALETTE.text})
            end
        end
    end

    -- ---- AI Center: quy trinh, ngan sach, phan bo RUM/AI ----
    renderV10=function()
        if closed or not v10Open then return end
        local okS,sum=pcall(V10.summary,ctx())
        local card=newCards(v10Frame,"V10Card",10)
        if not okS then
            card("LỖI HIỂN THỊ AI CENTER",{{text=clipText(tostring(sum),200),color=PALETTE.red}})
            return
        end
        local rows={}
        for i,st in ipairs(sum.steps) do
            rows[#rows+1]={text=("%d. %s %s%s"):format(i,SYM[st.status] or "?",st.label,st.note~="" and ("  —  "..clipText(st.note,70)) or ""),color=STC[st.status] or PALETTE.text}
        end
        card("QUY TRÌNH 9 BƯỚC",rows)

        rows={}
        local keyText={}
        for _,p in ipairs(V10.PROVIDERS) do keyText[#keyText+1]=PROV_LABEL[p]..(V10.hasKey(p) and " ✓" or " ✗") end
        rows[#rows+1]={text="Chế độ: "..string.upper(sum.mode).."  ·  Key: "..table.concat(keyText,"  ")}
        rows[#rows+1]={text=sum.authorized and "Quyền dự án: ĐÃ CẤP" or "Quyền dự án: CHƯA CẤP (Function Factory bị khoá)",color=sum.authorized and PALETTE.green or PALETTE.amber}
        for _,r in ipairs({"analyst","developer","reviewer"}) do
            local u=sum.usage[r]
            local pct=u.cap>0 and u.bytes/u.cap or 0
            rows[#rows+1]={text=("%s (%d%%): %d/%d byte  ·  %d/%d lượt"):format(ROLE_LABEL[r],math.floor((V10.config.share[r] or 0)*100+0.5),u.bytes,u.cap,u.calls,u.callCap or 0),color=pct>=0.9 and PALETTE.red or (pct>=0.6 and PALETTE.amber or PALETTE.text)}
        end
        if sum.aiPending then rows[#rows+1]={text="AI_PENDING ("..tostring(sum.aiPending.role).."): "..clipText(sum.aiPending.reason,60).." — đã lưu tiến độ, Scanner vẫn chạy",color=PALETTE.amber} end
        if sum.pendingJob then rows[#rows+1]={text="Chờ phản hồi: dán vào "..tostring(sum.pendingJob.reply).." rồi bấm NHẬN PHẢN HỒI",color=PALETTE.amber} end
        card("AI · NGÂN SÁCH · QUYỀN",rows)

        local mt=sum.metrics
        rows={
            {text=("RUM %d%% · AI %d%%  (mục tiêu %d/%d) — đếm thao tác pipeline, chưa phải token"):format(math.floor((1-mt.aiShare)*100+0.5),math.floor(mt.aiShare*100+0.5),math.floor(mt.rumTarget*100+0.5),math.floor(mt.aiTarget*100+0.5)),
                color=mt.aiShare>mt.aiTarget and PALETTE.amber or PALETTE.green},
            {text=("Thao tác RUM: %d  ·  Lượt AI: %d  ·  Reviewer tuỳ chọn %s"):format(mt.rum,mt.ai,mt.aiShare>mt.aiTarget and "ĐANG BỊ CHẶN (AI vượt mục tiêu)" or "được phép"),color=PALETTE.muted},
            {text=("Tri thức dùng chung: %d phân tích · %d lần phát triển · %d review (không phân tích trùng theo hash)"):format(mt.kAnalysis,mt.kDevelop,mt.kReview),color=PALETTE.muted},
            {text=("Tiến độ: %d lần lưu · gần nhất %s"):format(mt.saves,mt.lastSaveAt or "chưa"),color=PALETTE.muted},
        }
        card("PHÂN BỔ RUM / AI · TRI THỨC · TIẾN ĐỘ",rows)
    end

    -- ---- Function Center: chuc nang QA, thieu du lieu, source ung vien, xuat ----
    UIX.render.fn=function()
        if closed or UIX.mode~="fn" then return end
        local okS,sum=pcall(V10.summary,ctx())
        local card=newCards(fnFrame,"FnCard",10)
        if not okS then
            card("LỖI HIỂN THỊ FUNCTION CENTER",{{text=clipText(tostring(sum),200),color=PALETTE.red}})
            return
        end
        local rows
        if sum.catalog then
            local entries={}
            for _,e in ipairs(sum.catalog.entries) do entries[#entries+1]=e end
            local rank={VERIFIED=1,HYPOTHESIS_STRONG=2,HYPOTHESIS=3,INSUFFICIENT=4}
            table.sort(entries,function(a,b)
                if rank[a.status]~=rank[b.status] then return (rank[a.status] or 9)<(rank[b.status] or 9) end
                return tostring(a.id)<tostring(b.id)
            end)
            local c=sum.catalog.counts
            rows={{text=("VERIFIED %d · MẠNH %d · GIẢ THUYẾT %d · THIẾU DỮ LIỆU %d"):format(c.VERIFIED or 0,c.HYPOTHESIS_STRONG or 0,c.HYPOTHESIS or 0,c.INSUFFICIENT or 0),color=PALETTE.muted}}
            for i,e in ipairs(entries) do
                if i>10 then break end
                local btns
                if e.kind~="insufficient" and e.kind~="ai_candidate" then
                    if e.status=="VERIFIED" and e.verifiedBy=="owner" then
                        btns={{label="BỎ ✓",w=48,fn=function() V10.markVerified(e.id,false);V10.discover(V9,masterDb,histories[1]) end}}
                    elseif e.status~="VERIFIED" then
                        btns={{label="XÁC NHẬN",w=64,color=PALETTE.greenDark,fn=function() V10.markVerified(e.id,true);V10.discover(V9,masterDb,histories[1]) end}}
                    end
                end
                rows[#rows+1]={text=("[%s]%s %s"):format(e.status=="HYPOTHESIS_STRONG" and "MẠNH" or (e.status=="INSUFFICIENT" and "THIẾU" or (e.status=="HYPOTHESIS" and "GT" or "OK")),e.confidence and (" "..e.confidence.grade..tostring(e.confidence.score)) or "",clipText(e.label,60)),
                    color=e.status=="VERIFIED" and PALETTE.green or (e.status=="INSUFFICIENT" and PALETTE.muted or PALETTE.text),btns=btns}
            end
            card("CHỨC NĂNG QA CÓ THỂ PHÁT TRIỂN",rows)
        else
            card("CHỨC NĂNG QA CÓ THỂ PHÁT TRIỂN",{{text="Chưa có danh mục. Hoàn tất Scan 1 → Record → Scan 2 → Analysis rồi bấm TIẾP TỤC QUY TRÌNH.",color=PALETTE.muted}})
        end

        if #sum.requests>0 then
            rows={}
            for i,r in ipairs(sum.requests) do
                if i>8 then rows[#rows+1]={text=("… còn %d yêu cầu (xem file RUM_V10_PLAYTEST_REQUESTS)"):format(#sum.requests-8),color=PALETTE.muted};break end
                rows[#rows+1]={text=("%s/%s: %s"):format(clipText(r.system,22),r.field,clipText(r.instruction,70)),color=PALETTE.amber}
            end
            card("BỔ SUNG DỮ LIỆU · YÊU CẦU PLAYTEST",rows)
        end

        local names={}
        for n in pairs(sum.candidates) do names[#names+1]=n end
        table.sort(names)
        if #names>0 then
            rows={}
            for _,n in ipairs(names) do
                local c=sum.candidates[n]
                local nerr,nwarn=0,0
                for _,x in ipairs(c.findings or {}) do if x.severity=="error" then nerr=nerr+1 else nwarn=nwarn+1 end end
                local btns={}
                if c.status=="STATIC_PASS" or c.status=="RUNTIME_FAIL" or c.status=="PASS" then
                    btns[#btns+1]={label="PASS",w=40,color=PALETTE.greenDark,fn=function() V10.confirmRuntime(n,true,noteBox.Text);setMsg(n..": đã ghi nhận chạy PASS (do người kiểm thử xác nhận).") end}
                    btns[#btns+1]={label="FAIL",w=40,color=PALETTE.red,fn=function() V10.confirmRuntime(n,false,noteBox.Text);setMsg(n..": đã ghi nhận chạy FAIL, bấm TIẾP TỤC QUY TRÌNH để sửa.") end}
                end
                if c.status=="PASS" then
                    btns[#btns+1]={label="XUẤT LUA",w=62,color=PALETTE.greenDark,fn=function()
                        local ok,res=V10.export(n)
                        setMsg(ok and ("Đã xuất "..tostring(res).." (không UI, không key).") or ("Không xuất được: "..tostring(res)),not ok)
                    end}
                end
                rows[#rows+1]={text=("%s · %s · v%d · lỗi %d/cảnh báo %d · compile %s · review %s"):format(clipText(n,24),c.status,c.round or 0,nerr,nwarn,tostring(c.compile or "?"),c.review and c.review.verdict or "chưa"),
                    color=c.status=="PASS" and PALETTE.green or ((c.status=="STATIC_FAIL" or c.status=="RUNTIME_FAIL" or c.status=="NEEDS_HUMAN") and PALETTE.red or PALETTE.text),btns=btns}
            end
            card("SOURCE ỨNG VIÊN · KIỂM THỬ · SỬA LỖI",rows)
        end
        if #sum.exports>0 then
            rows={}
            for i=math.max(1,#sum.exports-4),#sum.exports do rows[#rows+1]={text=clipText(sum.exports[i].file,90),color=PALETTE.green} end
            card("ĐÃ XUẤT LUA (KHÔNG UI)",rows)
        end
    end

    task.spawn(function()
        while not closed do
            if v10Open then pcall(renderV10) end
            if UIX.mode=="fn" and UIX.render.fn then pcall(UIX.render.fn) end
            task.wait(3)
        end
    end)
    log("INFO","V10: AI Center + Function Center sẵn sàng (key đã lưu: "..((V10.hasKey("gemini") and "Gemini ") or "")..((V10.hasKey("groq") and "Groq ") or "")..((V10.hasKey("openrouter") and "OpenRouter ") or "")..") — NOT TESTED")
end)
if not okV10ui then warn("[RUM V10] UI error: "..tostring(errV10ui)) end
end


-- ======================= V11 EXPORT: tep du lieu goc + phan tich, ghi tung phan, doc lai, che du lieu nhay cam, khong mat am tham =======================
do
    local SC=RUM.Scanner
    local IN=RUM.Intel
    local U=RUM.Util
    local V=RUM.V11
    local function r2(n) return math.floor((tonumber(n) or 0)*100+0.5)/100 end
    local function refName() return "RUM_V11_REFERENCE_"..tostring(game.PlaceId)..".json" end
    local function loadReference()
        local caps=RUM.Storage.caps()
        if not (caps.read and caps.exists) then return nil,"fs_unavailable" end
        local okR,txt=pcall(RUM.Storage.read,refName())
        if not okR or not txt then return nil,"no_file" end
        local d=U.jdec(txt)
        if type(d)~="table" then return nil,"invalid_json" end
        return d
    end
    local function sampleFrames(fn)
        local st={n=0,sum=0,max=0}
        local last=os.clock()
        local conn
        pcall(function()
            conn=game:GetService("RunService").Heartbeat:Connect(function()
                local now=os.clock();local dt=now-last;last=now
                st.n=st.n+1;st.sum=st.sum+dt
                if dt>st.max then st.max=dt end
            end)
        end)
        fn()
        if conn then pcall(function() conn:Disconnect() end) end
        return {frames=st.n,avgMs=st.n>0 and math.floor(st.sum/st.n*100000+0.5)/100 or nil,maxMs=math.floor(st.max*100000+0.5)/100}
    end
    -- Benchmark tong hop: dung C.Spill rieng + tep tam rieng, khong dung nhat ky that. Do do tre/khung hinh luc nhan roi va luc co tai.
    local function runSynthetic()
        local caps=RUM.Storage.caps()
        if not (caps.write and caps.append) then return {status="SKIPPED",reason="fs_unavailable"} end
        local tmp="RUM_V11_BENCH_TMP.jsonl"
        if not RUM.Storage.write(tmp,"",{raw=true}) then return {status="SKIPPED",reason="temp_write_failed"} end
        local sp=RUM.Spill.new({name=tmp,queueMax=100000,batch=300,encode=U.jenc,append=RUM.Storage.append})
        sp.start(tmp)
        local N,CH=2000,50
        local base=sampleFrames(function() task.wait(0.6) end)
        local ram0=collectgarbage("count")
        local secs=0
        local sample={argc=3,values={["1"]="BuyItem",["2"]={_t="table",fields={id=12,qty=3,tag="x"}},["3"]=true}}
        local load=sampleFrames(function()
            local i=0
            while i<N do
                local t0=os.clock()
                for _=1,CH do
                    i=i+1
                    sp.push({k="out",i=i,t=i*0.01,c=i*0.01,w="namecall",r="Bench.Remote",m="FireServer",cl="RemoteEvent",u="BENCH",a="BuyItem",x=sample,v=nil})
                end
                pcall(sp.flush,1)
                secs=secs+(os.clock()-t0)
                task.wait()
            end
            local guard=0
            while sp.pending()>0 and not sp.disabledReason and guard<400 do
                local t0=os.clock()
                pcall(sp.flush,2)
                secs=secs+(os.clock()-t0)
                task.wait();guard=guard+1
            end
        end)
        local ram1=collectgarbage("count")
        local st=sp.stats()
        local bytes
        local okB,txt=pcall(RUM.Storage.read,tmp)
        if okB and txt then bytes=#txt end
        local removed=false
        if type(delfile)=="function" then removed=pcall(delfile,tmp) end
        return {status="OK",records=N,seconds=secs,bytes=bytes,written=st.written,failures=st.failures,queueDropped=st.queueDropped,encodeFail=st.encodeFail,
            ramDeltaKb=math.floor((ram1-ram0)*10+0.5)/10,frameBaseline=base,frameUnderLoad=load,tempFileRemoved=removed}
    end
    local function gather(yield)
        local okF,ver=pcall(V7.finishRecording,yield,V9.allCalls(masterDb))
        if not okF then ver={status="UNVERIFIED",reasons={{code="verify_error",detail=tostring(ver):sub(1,100)}}} end
        if not busy then
            busy=true
            local okA,errA=xpcall(function() return V9.analyzeAll(masterDb,histories[1],yield) end,scannerTrace)
            busy=false
            if not okA then log("WARN","V11 export: phân tích lại lỗi: "..tostring(errA):sub(1,100)) end
        end
        local u=V9.last and V9.last.unified
        if not u then return nil,"chưa có kết quả phân tích (hãy SCAN hoặc REC trước)" end
        local c={ver=ver,it=u.intel or {}}
        c.calls=V9.allCalls(masterDb)
        local dl=IN.diskLast
        c.dl=dl
        c.diskRecs=IN.diskRecs
        for _,x in ipairs(dl and dl.calls or {}) do c.calls[#c.calls+1]=x end
        c.cr=V7.captureReport()
        c.sid=V7.sessionId
        c.sinfo=V.sessionInfo()
        local called,unc,known={}, {}, {}
        for _,x in ipairs(c.calls) do called[tostring(x.remote)]=true end
        for id,rm in pairs(masterDb and masterDb.remotes or {}) do
            local sid_=tostring(id)
            known[#known+1]={id=sid_,className=type(rm)=="table" and rm.className or nil}
            if not called[sid_] then unc[#unc+1]=sid_ end
        end
        table.sort(unc)
        table.sort(known,function(a,b) return a.id<b.id end)
        c.unc,c.known=unc,known
        local okS,schema=pcall(IN.argumentSchema,c.calls,{maxRemotes=200})
        c.schema=okS and schema or {}
        c.behavior=IN.v11ScriptBehavior({session=c.sid,calls=c.calls,known=known,intel=c.it})
        local ref,why=loadReference()
        c.refStatus=ref and "LOADED" or ("NO_REFERENCE:"..tostring(why))
        c.refCmp=IN.referenceCompare(ref,c.behavior,c.schema)
        -- phan tich remote sau: moi khoi chay doc lap, loi duoc ghi lai, khong lam hong ca lan xuat
        c.analysisErrors={}
        local function try(name,fn,...)
            local okA,res=pcall(fn,...)
            if okA and type(res)=="table" then return res end
            c.analysisErrors[#c.analysisErrors+1]={step=name,error=tostring(res):sub(1,100)}
            return {}
        end
        c.incomingAll={}
        for _,e in ipairs(V7.comm.rawIncoming or {}) do c.incomingAll[#c.incomingAll+1]=e end
        for _,e in ipairs(dl and dl.incoming or {}) do c.incomingAll[#c.incomingAll+1]=e end
        c.roles=try("argRoles",IN.argRoles,c.calls)
        c.responses=try("pairResponses",IN.pairResponses,c.calls,c.incomingAll)
        c.deps=try("remoteDeps",IN.remoteDeps,c.calls)
        c.rates=try("rateLimits",IN.rateLimits,c.calls)
        c.argOutcome=try("argOutcome",IN.argOutcome,c.calls)
        c.dist=try("argDist",IN.argDist,c.calls)
        c.callers=try("callerNorm",IN.callerNorm,c.calls)
        c.baseline=try("remoteBaseline",IN.remoteBaseline,RUM.Unify.ledger,c.sid,nil,c.behavior)
        c.severity=try("schemaSeverity",IN.schemaSeverity,c.it.schemaEvolution)
        c.dossier=try("remoteDossier",IN.remoteDossier,{session=c.sid,behavior=c.behavior,roles=c.roles,responses=c.responses,deps=c.deps,rates=c.rates,argOutcome=c.argOutcome,
            dist=c.dist,callers=c.callers,baseline=c.baseline,severity=c.severity,fuzz=V.fuzzAllow~=nil})
        -- 7 module quan sat them: Action Recorder, UI Lifecycle, Dependency Report, State Change Tracker, Server Response Logger, Failure Analyzer, Function Verifier
        c.actionLog=try("actionLog",IN.actionLog,histories[1],c.calls)
        c.uiLife=try("uiLifecycle",IN.uiLifecycle,histories[1],c.calls)
        c.depReport=try("dependencyReport",IN.dependencyReport,c.deps,c.uiLife)
        c.stateChanges=try("stateChangeLog",IN.stateChangeLog,V9.ST,c.actionLog,c.calls)
        c.serverLog=try("serverResponseLog",IN.serverResponseLog,c.incomingAll,c.responses)
        c.failures=try("failureAnalysis",IN.failureAnalysis,c.calls,c.rates)
        c.verifier=try("functionVerifier",IN.functionVerifier,c.behavior,c.failures)
        -- nang cap vong nay: ban do y nghia, vong doi hanh dong, do tin cay, noi dung moi, mau thuan, heatmap (deu dung lai du lieu o tren)
        c.semantic=try("semanticMap",IN.semanticMap,c.calls)
        c.lifecycle=try("actionLifecycle",IN.actionLifecycle,c.actionLog,c.calls)
        c.confidence=try("confidenceEngine",IN.confidenceEngine,c.dossier)
        c.dynamic=try("dynamicContent",IN.dynamicContent,c.calls,c.uiLife)
        c.contradictions=try("contradictionReport",IN.contradictionReport,c.calls)
        c.heatmap=try("coverageHeatmap",IN.coverageHeatmap,c.known,c.unc,c.semantic)
        return c
    end
    function V.buildDossier()
        local c,err=gather(function() task.wait() end)
        if not c then return false,err end
        V.lastDossier=c.dossier
        V.dossierAt=U.utc()
        return true,("Đã phân tích %d remote"):format(c.dossier.remotes or 0)
    end
    -- Fuzz/replay: CHI chay khi co tep RUM_V11_FUZZ_ALLOW.json do nguoi dung tu tao (co chuoi dong y), remote nam trong danh sach,
    -- tham so khong dong, bien the nam trong MIEN DA QUAN SAT. Tu dung khi gap loi.
    local function setPath(args,path,value)
        local idx,rest=path:match("^a(%d+)(.*)$")
        idx=tonumber(idx)
        if not idx then return false end
        if rest=="" then args[idx]=value;return true end
        local segs={}
        for seg in rest:gmatch("[%.%[][^%.%[]*") do
            segs[#segs+1]=(seg:sub(1,1)=="[") and tonumber(seg:match("%[(%d+)%]")) or seg:sub(2)
        end
        local cur=args[idx]
        for i=1,#segs-1 do
            if type(cur)~="table" then return false end
            cur=cur[segs[i]]
        end
        if type(cur)~="table" or segs[#segs]==nil then return false end
        cur[segs[#segs]]=value
        return true
    end
    local function deepCopy(v,seen)
        if type(v)~="table" then return v end
        seen=seen or {}
        if seen[v] then return seen[v] end
        local o={}
        seen[v]=o
        for k,x in next,v do o[k]=deepCopy(x,seen) end
        return o
    end
    function V.runFuzz(path, opts)
        opts = opts or {}
        if not V.enabled then return false,"V11 đang tắt" end
        local al=V.fuzzAllow
        if not (al and (al.allowAll or (al.remotes and al.remotes[path]))) then
            return false,"remote bị chặn bởi cấu hình allow"
        end
        if V.fuzzBusy then return false,"đang chạy" end
        local r
        for _,x in pairs(V7.comm.remotes) do if x.path==path then r=x;break end end
        if not r or not r.fuzzInst or not r.fuzzSamples or #r.fuzzSamples==0 then
            return false,"chưa có mẫu gọi gốc cho remote này"
        end

        local sid = V7.sessionId
        local re, rate
        if opts.auto then
            local calls = V9.allCalls(masterDb)
            local rolesRes = IN.argRoles(calls)
            local ratesRes = IN.rateLimits(calls)
            re = rolesRes.remotes and rolesRes.remotes[path]
            for _,x in ipairs(ratesRes.remotes or {}) do if x.remote==path then rate=x;break end end
        else
            local c,err=gather(function() task.wait() end)
            if not c then return false,err end
            sid = c.sid
            re = c.roles.remotes and c.roles.remotes[path]
            for _,x in ipairs(c.rates.remotes or {}) do if x.remote==path then rate=x;break end end
        end

        local plan = re and IN.fuzzPlan(re,rate,{maxVariants=al.maxVariants}) or {variants={},spacingSeconds=al.spacing or 1.5}
        if #plan.variants == 0 then
            plan.variants = {{replay=true, basis="replay mẫu gốc đã quan sát"}}
            plan.spacingSeconds = plan.spacingSeconds or al.spacing or 1.5
        end

        local sample=r.fuzzSamples[#r.fuzzSamples]
        local ST=V9.ST
        local results,stopped={}, nil
        V.fuzzBusy=true
        for i,v in ipairs(plan.variants) do
            if closed then stopped="đã đóng";break end
            local args=deepCopy(sample.args)
            local n=args.n or #args
            if not v.replay and not setPath(args,v.path,v.to) then
                results[#results+1]={variant=v,sent=false,error="không đặt được đường dẫn tham số"}
            else
                local t0=os.clock()
                local st0=ST and ST.log and #ST.log or 0
                local in0=#V7.comm.rawIncoming
                local okS,errS=pcall(function()
                    if sample.method=="InvokeServer" then return r.fuzzInst:InvokeServer(table.unpack(args,1,n)) end
                    return r.fuzzInst:FireServer(table.unpack(args,1,n))
                end)
                task.wait(1.5)
                local keys={}
                if ST and ST.log then for k=st0+1,#ST.log do local e=ST.log[k];if e and #keys<8 then keys[#keys+1]=tostring(e.k) end end end
                results[#results+1]={variant=v,sent=true,ok=okS,error=(not okS) and tostring(errS):sub(1,100) or nil,stateKeysChanged=keys,incomingEvents=#V7.comm.rawIncoming-in0,seconds=r2(os.clock()-t0)}
                if not okS then stopped="lỗi khi gửi: dừng";break end
            end
            if i < #plan.variants then task.wait(plan.spacingSeconds) end
        end
        V.fuzzBusy=false
        r.fuzzAutoDone=true

        local rep_={schema="RUM_V11_FUZZ_V1",remote=path,session=sid,utc=U.utc(),auto=opts.auto==true,planned=#plan.variants,executed=#results,stopped=stopped,spacingSeconds=plan.spacingSeconds,results=IN.plain(results),
            note="Tự động replay/fuzz trên giá trị đã quan sát. Kết quả (state đổi / sự kiện server->client) đo trong cửa sổ 1,5 giây."}
        local fname=("RUM_V11_%s_%s_Fuzz_%s.json"):format(tostring(game.PlaceId),tostring(sid),tostring(path):gsub("[^%w]","_"):sub(-40))
        local w=V.writeVerified(fname,U.jenc(rep_),"json",{redact=V.redactExport,folder=true})
        V.lastFuzz={at=U.utc(),remote=path,file=w.file or fname,status=w.status,executed=#results,stopped=stopped}
        local summaryMsg=("Fuzz/Replay %s: đã gửi %d/%d%s · tệp %s"):format(path,#results,#plan.variants,stopped and (" ("..stopped..")") or "",w.status)
        V.fuzzMsg=summaryMsg
        return w.status=="VERIFIED",summaryMsg
    end

    local autoFuzzQueue, autoFuzzRunning = {}, false
    function V.queueAutoFuzz(path)
        if not V.fuzzAutoRun or closed or not path then return end
        autoFuzzQueue[#autoFuzzQueue+1]=path
        if autoFuzzRunning then return end
        autoFuzzRunning=true
        task.spawn(function()
            while #autoFuzzQueue>0 and not closed do
                local nextPath=table.remove(autoFuzzQueue,1)
                local spacing=(V.fuzzAllow and V.fuzzAllow.spacing) or 2
                while V.fuzzBusy and not closed do task.wait(0.25) end
                if not closed then
                    pcall(V.runFuzz,nextPath,{auto=true})
                end
                task.wait(spacing)
            end
            autoFuzzRunning=false
        end)
    end

    local function enqueuePendingRemotes()
        if not V.fuzzAutoRun or closed then return end
        for _,r in pairs(V7.comm.remotes) do
            if r.path and r.fuzzInst and r.fuzzSamples and #r.fuzzSamples>0 and not r.fuzzQueued and not r.fuzzAutoDone then
                r.fuzzQueued=true
                V.queueAutoFuzz(r.path)
            end
        end
    end
    RUM.Bus.on("scan:done",enqueuePendingRemotes)
    RUM.Bus.on("playtest:stop",enqueuePendingRemotes)
    function V.saveReference()
        if not V.enabled then return false,"V11 đang tắt" end
        local yield=function() task.wait() end
        local c,err=gather(yield)
        if not c then return false,err end
        local ref=IN.referenceBuild(c.behavior,c.schema,game.PlaceId,c.sid,U.utc())
        local text=U.jenc(ref)
        if not text then return false,"không mã hóa được nhật ký chuẩn" end
        local r=V.writeVerified(refName(),text,"json",{redact=false})
        V.lastReference={at=U.utc(),file=refName(),status=r.status,remotes=U.count(ref.remotes),error=r.error}
        if r.status~="VERIFIED" then return false,("Nhật ký chuẩn: %s%s"):format(r.status,r.error and (" ("..r.error..")") or "") end
        return true,("Đã lưu nhật ký chuẩn %s (%d remote), đọc lại khớp"):format(refName(),V.lastReference.remotes)
    end
    local function runV11Export()
        if not V.enabled then return false,"V11 đang tắt (chế độ tương thích V10.9: "..tostring(V.compatReason or V.rolledBack or "?")..")" end
        local yield=function() task.wait() end
        IN.plainReset()
        local c,err=gather(yield)
        if not c then return false,err end
        local it,calls,sid,cr,dl,ver=c.it,c.calls,c.sid,c.cr,c.dl,c.ver
        local prefix=("RUM_V11_%s_%s_"):format(tostring(game.PlaceId),tostring(sid))
        local lines,rawStats=IN.v11Raw(calls,V7.comm.rawIncoming,sid,c.sinfo,c.diskRecs)
        local enc,encFail={}, 0
        local clk=IN.clockSync(lines)
        -- CSV phang (A6): moi su kien 1 dong; tham so cat o 300 ky tu (co dem), du lieu day du van o Remote_Raw
        local csv={"n,dir,seq,t,clock,serverTime,remote,method,via,source,observation,outcome,latency,invokeSeconds,argsFidelity,args,ret"}
        local csvCut,csvRed=0,0
        local function csvCell(v)
            v=tostring(v==nil and "" or v)
            -- Prevent formula execution when spreadsheet software imports text.
            if v:match("^%s*[=+@%-]") or v:match("^[\t\r\n]") then v="'"..v end
            return '"'..v:gsub('"','""')..'"'
        end
        local function redactCell(str)
            if not V.redactExport or str=="" then return str end
            local low=str:lower()
            if low:find("pass",1,true) or low:find("token",1,true) or low:find("secret",1,true) or low:find("key",1,true) or low:find("auth",1,true) or low:find("cookie",1,true) or low:find("session",1,true) or low:find("@",1,true) or low:find("bearer",1,true) or low:find("warning:",1,true) then
                local okR,t2,_,total=pcall(V.redactText,str)
                if not okR or type(t2)~="string" then error("csv_redaction_failed",0) end
                csvRed=csvRed+(total or 0);return t2
            end
            return str
        end
        local argTable,argDedup={}, 0
        for i,l in ipairs(lines) do
            if l.record=="event" then
                local aj=redactCell(type(l.args)=="table" and (U.jenc(l.args) or "[ENCODE_ERROR]") or tostring(l.args or ""))
                if #aj>300 then aj=aj:sub(1,300).."…";csvCut=csvCut+1 end
                local rj=redactCell(l.ret~=nil and (U.jenc(l.ret) or tostring(l.ret)) or "")
                if #rj>200 then rj=rj:sub(1,200).."…";csvCut=csvCut+1 end
                csv[#csv+1]=table.concat({l.n,csvCell(l.dir),l.seq or "",l.t or "",l.clock or "",l.serverTime or "",csvCell(l.remote),csvCell(l.method),csvCell(l.via),csvCell(l.source),csvCell(l.observation),
                    csvCell(l.outcome),l.latency or "",l.invokeSeconds or "",csvCell(l.argsFidelity),csvCell(aj),csvCell(rj)},",")
                if V.compactRaw and type(l.args)=="table" and #aj>40 then
                    local js=U.jenc(l.args)
                    if js then
                        local h=tostring(U.hash(js))..":"..#js
                        if argTable[h]==nil then argTable[h]=l.args else argDedup=argDedup+1 end
                        l.argsRef=h;l.args=nil
                    end
                end
            end
            local s=U.jenc(l)
            if not s or s:find("\n",1,true) then
                encFail=encFail+1
                s=U.jenc({record="event",n=l.n,remote=l.remote,encodeError=true})
            end
            enc[#enc+1]=s
            if i%400==0 then yield() end
        end
        local rawCuts=IN.plainStats()
        local envCompat
        do local okC,x=pcall(IN.compat,cr.env);if okC then envCompat=x end end
        local TL=IN.v11Timeline(calls,V9.ST or nil,it,sid)
        local dst=dl and dl.stats or {}
        local sp=cr.spill or {}
        local cp=cr.capture or {}
        local loss={
            {id="plain_depth_cut",count=rawCuts.depth,affectsRaw=true,note="Cấu trúc lồng quá sâu bị cắt khi chuyển sang JSON"},
            {id="plain_elements_cut",count=rawCuts.elems,affectsRaw=true,note="Bảng quá nhiều phần tử bị cắt khi chuyển sang JSON"},
            {id="encode_failed_lines",count=encFail,affectsRaw=true,note="Dòng không mã hóa được thành JSON"},
            {id="timeline_oldest_dropped",count=TL.truncatedOldest or 0,note="Timeline giữ sự kiện mới nhất; sự kiện cũ nhất bị bỏ"},
            {id="timeline_state_dropped",count=TL.stateEventsDropped or 0,note="Sự kiện state vượt giới hạn timeline"},
            {id="disk_merge_truncated",count=(dst.truncated or 0)+(dst.inTruncated or 0),note="Bản ghi đĩa vượt maxKeep khi ghép vào phân tích (Remote_Raw vẫn đọc trực tiếp từ đĩa)"},
            {id="ram_raw_cap_drops",count=(cp.rawCapDrops or 0)+(cp.rawInCapDrops or 0),note="RAM đầy nên bỏ; đĩa vẫn giữ nếu ghi đĩa hoạt động"},
            {id="spill_lost_before_disk",count=(sp.queueDropped or 0)+(sp.encodeFail or 0)+(sp.lostAfterDisable or 0),affectsRaw=true,note="Bản ghi mất trước khi xuống đĩa"},
            {id="record_errors",count=cp.recordErrors or 0,affectsRaw=true,note="Lỗi nội bộ khi ghi một lần gọi"},
            {id="foreign_session_excluded",count=rawStats.foreign or 0,note="Bản ghi của phiên khác bị loại khỏi tệp này (có chủ đích)"},
            {id="csv_cells_cut",count=csvCut,note="Ô tham số/giá trị trả về trong Remote_Flat.csv bị cắt (dữ liệu đầy đủ ở Remote_Raw)"},
            {id="remote_analysis_errors",count=#(c.analysisErrors or {}),note="Bước phân tích remote sâu bị lỗi (xem Capture_Diagnostics.analysisErrors)"},
            {id="dossier_remotes_omitted",count=(c.dossier and c.dossier.omittedRemotes) or 0,note="Remote vượt giới hạn thẻ dossier"},
            {id="arg_roles_remotes_omitted",count=(c.roles and c.roles.omittedRemotes) or 0,note="Remote vượt giới hạn phân tích vai trò tham số"},
            {id="deps_events_truncated",count=(c.deps and c.deps.eventsTruncatedOldest) or 0,note="Lần gọi cũ nhất bị bỏ khi dựng đồ thị phụ thuộc"},
            {id="action_log_unavailable",count=(c.actionLog and c.actionLog.status=="NO_TIMELINE") and 1 or 0,note="Không có bản ghi sự kiện cục bộ cho Action Recorder/UI Lifecycle (cần SCAN/REC)"},
            {id="module_analysis_errors",count=#(c.analysisErrors or {}),note="Một trong 7 module phân tích thêm bị lỗi, xem Capture_Diagnostics.analysisErrors"},
            {id="semantic_lifecycle_confidence_errors",count=#(c.analysisErrors or {}),note="Một trong các module Semantic Map/Action Lifecycle/Confidence/Dynamic Content/Contradiction/Heatmap bị lỗi, xem Capture_Diagnostics.analysisErrors"},
        }
        local bench
        do
            local okB,syn=pcall(runSynthetic)
            local synIn=(okB and type(syn)=="table" and syn.status=="OK") and syn or nil
            bench=IN.v11Benchmark({capture=cp,ramKb=collectgarbage("count"),synthetic=synIn})
            if synIn then bench.synthetic.status="OK";bench.synthetic.tempFileRemoved=synIn.tempFileRemoved;bench.synthetic.queueDropped=synIn.queueDropped
            else bench.synthetic={status=(okB and type(syn)=="table" and syn.status) or "ERROR",reason=(okB and type(syn)=="table") and syn.reason or tostring(syn):sub(1,100)} end
        end
        local files,bad={}, {}
        local redTotal,redPer=0,{}
        local function put(sp_)
            local text=sp_.text
            if not text then
                text=U.jenc(sp_.data)
                if not text then
                    files[#files+1]={name=prefix..sp_.key,status="FAILED",error="encode_error"}
                    bad[#bad+1]=sp_.key..": encode_error"
                    return
                end
            end
            local r=V.writeVerified(prefix..sp_.key,text,sp_.kind,{redact=V.redactExport,folder=true})
            local row={name=r.file,status=r.status,bytes=r.bytes,bytesOnDisk=r.bytesOnDisk,parts=r.parts,lines=r.lines,error=r.error,redactions=r.redactions or 0,hash=r.hash}
            redTotal=redTotal+(r.redactions or 0)
            if (r.redactions or 0)>0 then redPer[sp_.key]=r.redactedBy end
            files[#files+1]=row
            if r.status~="VERIFIED" then bad[#bad+1]=("%s: %s%s"):format(sp_.key,r.status,r.error and (" ("..tostring(r.error)..")") or "") end
            yield()
        end
        local mx=c.behavior.summary and c.behavior.summary.matrix
        local cov=IN.v11Coverage({session=sid,intel=it,calls=calls,uncalled=c.unc,verify=ver,incomingDropped=V7.comm.rawInDropped,directHook=cr.directHook,disk=dst,diskRecs=c.diskRecs,matrixCounts=mx})
        c.behavior.referenceComparison=c.refCmp
        local first={
            {key="Remote_Analysis.json",kind="json",data={schema="RUM_V11_ANALYSIS_V1",session=sid,sessionInfo=IN.plain(c.sinfo),remoteLog=IN.plain(it.remoteLog),argSchema=IN.plain(it.argSchema),comm=IN.plain(it.comm),
                schemaEvolution=IN.plain(it.schemaEvolution),smartCorrelation=IN.plain(it.smart),protocol=IN.plain(it.protocol),note="Phân tích Remote và tham số; kết luận là giả thuyết quan sát phía client."}},
            {key="Behavior_Timeline.json",kind="json",data=TL},
            {key="Coverage_Report.json",kind="json",data=cov},
            {key="Script_Behavior_Report.json",kind="json",data=c.behavior},
            {key="Runtime_Benchmark.json",kind="json",data=bench},
        }
        -- Remote_Raw: 1 tep neu <= 8MB, nguoc lai chia theo dong (moi phan doc lai rieng, khong vuong gioi han doc 48MB) + tep chi muc co hash
        local MAXPART=8*1024*1024
        local totalBytes=0
        for _,x in ipairs(enc) do totalBytes=totalBytes+#x+1 end
        local rawSpecs={}
        if totalBytes<=MAXPART then
            rawSpecs[1]={key="Remote_Raw.jsonl",kind="jsonl",text=table.concat(enc,"\n").."\n"}
        else
            local cur,curB,no={}, 0,1
            local function flush()
                if #cur>0 then rawSpecs[#rawSpecs+1]={key=("Remote_Raw.part%03d.jsonl"):format(no),kind="jsonl",text=table.concat(cur,"\n").."\n"};no=no+1;cur={};curB=0 end
            end
            for _,x in ipairs(enc) do
                if curB+#x+1>MAXPART then flush() end
                cur[#cur+1]=x;curB=curB+#x+1
            end
            flush()
        end
        for _,sp_ in ipairs(rawSpecs) do put(sp_) end
        local rawFileRows={}
        for k=1,#rawSpecs do rawFileRows[#rawFileRows+1]=files[#files-#rawSpecs+k] end
        local verifiedBytes,verifiedLines,verifiedParts=0,0,0
        for _,row in ipairs(rawFileRows) do
            if row.status=="VERIFIED" then
                verifiedBytes=verifiedBytes+(row.bytesOnDisk or 0)
                verifiedLines=verifiedLines+(row.lines or 0)
                verifiedParts=verifiedParts+1
            end
        end
        put({key="Remote_Raw.index.json",kind="json",data={schema="RUM_V11_RAW_INDEX_V1",session=sid,parts=IN.plain(rawFileRows),totalLines=verifiedLines,totalBytes=verifiedBytes,expectedLines=#enc,expectedBytesBeforeRedaction=totalBytes,allPartsVerified=verifiedParts==#rawFileRows,maxPartBytes=MAXPART,
            compactArgs=V.compactRaw==true,note="Nối các phần theo thứ tự part để được toàn bộ Remote_Raw. hash do bộ băm nội bộ (không phải mật mã) để phát hiện hỏng/sửa, không chống giả mạo."}})
        put({key="Remote_Flat.csv",kind="csv",text=table.concat(csv,"\n").."\n"})
        if V.compactRaw then put({key="Remote_ArgsTable.json",kind="json",data={schema="RUM_V11_ARGS_TABLE_V1",entries=IN.plain(argTable),dedupedEvents=argDedup,note="argsRef trong Remote_Raw trỏ tới khóa ở đây."}}) end
        put({key="Remote_Dossier.json",kind="json",data=c.dossier})
        put({key="Action_Log.json",kind="json",data=c.actionLog})
        put({key="UI_Lifecycle.json",kind="json",data=c.uiLife})
        put({key="Dependency_Report.json",kind="json",data=c.depReport})
        put({key="State_Changes.json",kind="json",data=c.stateChanges})
        put({key="Server_Responses.json",kind="json",data=c.serverLog})
        put({key="Failure_Analysis.json",kind="json",data=c.failures})
        put({key="Function_Verification.json",kind="json",data=c.verifier})
        put({key="Semantic_Map.json",kind="json",data=c.semantic})
        put({key="Action_Lifecycle.json",kind="json",data=c.lifecycle})
        put({key="Confidence_Report.json",kind="json",data=c.confidence})
        put({key="Dynamic_Content.json",kind="json",data=c.dynamic})
        put({key="Contradiction_Report.json",kind="json",data=c.contradictions})
        put({key="Coverage_Heatmap.json",kind="json",data=c.heatmap})
        put({key="Remote_Graph.json",kind="json",data={schema="RUM_V11_REMOTE_GRAPH_V1",session=sid,dependencies=c.deps,requestResponse=c.responses,rateLimits=c.rates,valueToOutcome=c.argOutcome,distributions=c.dist,
            baseline=c.baseline,schemaSeverity=c.severity,roles={omittedRemotes=c.roles.omittedRemotes,remotes=c.roles.remotes},note="Đồ thị và thống kê toàn cục; mỗi remote có thẻ riêng trong Remote_Dossier.json. Mọi quan hệ là giả thuyết quan sát phía client."}})
        V.lastDossier=c.dossier;V.dossierAt=U.utc()
        for _,sp_ in ipairs(first) do put(sp_) end
        local completeness=IN.v11Completeness(rawStats,loss,redTotal,dst,cp,sp)
        local okDI,dataIntegrity=pcall(IN.dataIntegrityReport,loss,completeness)
        if not okDI or type(dataIntegrity)~="table" then dataIntegrity={schema="RUM_V11_DATA_INTEGRITY_V1",verdict="ERROR",error=tostring(dataIntegrity):sub(1,120)} end
        local lossRows={}
        for _,l in ipairs(loss) do lossRows[#lossRows+1]=l end
        local redaction={enabled=V.redactExport==true,total=redTotal,perFile=redPer,method="heuristic: cookie .ROBLOSECURITY, email, Bearer, khóa JSON password/token/secret/apikey/authorization/cookie/sessionid/accesskey, mẫu API key",
            note=V.redactExport and "Dữ liệu xuất đã được che. Nhật ký thô trên đĩa (RUM_MASTER_..._REMOTE_RAW.jsonl) KHÔNG bị che." or "Che dữ liệu đang TẮT: tệp xuất giữ nguyên giá trị."}
        put({key="Data_Integrity.json",kind="json",data=dataIntegrity})
        local second={
            {key="Capture_Diagnostics.json",kind="json",data=IN.v11Diagnostics({session=sid,captureReport=cr,disk=dst,verify=ver,compat=envCompat,exportFailures=(V.exportFailures or 0)+encFail,completeness=completeness,benchmark=bench.live,clockSync=clk,analysisErrors=c.analysisErrors})},
        }
        for _,sp_ in ipairs(second) do put(sp_) end
        local fullSpec={key="RUM_Full_Report.json",kind="json",data=IN.v11Full({utc=U.utc(),session=c.sinfo,mode=V.mode,enabled=V.enabled,compatReason=V.compatReason,rolledBack=V.rolledBack,regression=V.regression,
            verify=ver,disk=dst,files=files,intel=it,compare=it.sessionCompare,completeness=completeness,lossLedger=lossRows,redaction=redaction,scriptBehavior=c.behavior,reference=c.refCmp,benchmark=bench,
            counts={callsTotal=#calls,rawLines=#lines,rawEvents=rawStats.events,remotesKnown=#c.known,remotesNeverCalled=#c.unc,encodeFailures=encFail,rawParts=#rawSpecs,dossierRemotes=c.dossier and c.dossier.remotes,dependencyEdges=c.deps and c.deps.edgeTotal,csvRedactions=csvRed,compactDedupedEvents=argDedup,
                actions=c.actionLog and c.actionLog.total,uiIntervals=c.uiLife and c.uiLife.total,stateChanges=c.stateChanges and #(c.stateChanges.changes or {}),failingRemotes=c.failures and #(c.failures.remotes or {}),verifiedWorking=c.verifier and c.verifier.summary and c.verifier.summary.VERIFIED_WORKING,
                noisyStateKeys=c.stateChanges and c.stateChanges.noisyKeysCount,contradictionsFound=c.contradictions and c.contradictions.total,
                dynamicNewRemotes=c.dynamic and c.dynamic.newRemotesCalledMidSession and #c.dynamic.newRemotesCalledMidSession,dataIntegrityVerdict=dataIntegrity.verdict}})}
        put(fullSpec)
        V.lastExport={at=U.utc(),files=files,ok=#bad==0,completeness=completeness,benchmark=bench,reference=c.refCmp,redaction=redaction,behavior=c.behavior.summary,dossier=c.dossier,clock=clk,functionVerification=c.verifier and c.verifier.summary,actionsCount=c.actionLog and c.actionLog.total}
        if #bad>0 then
            V.exportFailures=(V.exportFailures or 0)+#bad
            return false,("%d/%d tệp KHÔNG xác minh được: %s"):format(#bad,#files,table.concat(bad,"; "))
        end
        return true,("%d/%d tệp đã ghi và đọc lại khớp (%s*) · dữ liệu gốc %s · đã che %d giá trị"):format(#files,#files,prefix,completeness.intact and "NGUYÊN VẸN" or "KHÔNG nguyên vẹn (xem Full report)",redTotal)
    end
    SC.exporter("v11","V11 Auto-Fuzz: Remote_Raw + Dossier/Graph + Action/UI/State/Response/Failure/Verification (ghi rồi đọc lại, che dữ liệu nhạy cảm)",runV11Export,true,95)
    RUM.Tests.add("v11: muc xuat V11 da dang ky va duoc chon mac dinh",function()
        local ex=SC.exporters.v11
        if not ex or type(ex.fn)~="function" then return false,"thieu exporter" end
        return RUM.V11~=nil and RUM.V11.VERSION=="11.0" and type(RUM.V11.saveReference)=="function" and type(RUM.V11.redactText)=="function","V11 module"
    end)
end

-- ======================= UI: NUT EXPORT (1 cham la xuat toan bo; bang tuy chinh rieng de chon bot neu muon) =======================
do
    local SC=RUM.Scanner
    local exportBtn=button(scanPanel,"EXPORT",UDim2.new(1,-100,0,12),UDim2.fromOffset(92,40),PALETTE.purple)
    exportBtn.TextSize=13
    create("UIStroke",exportBtn,{Color=PALETTE.greenDark,Thickness=1})
    local optBtn=button(scanPanel,"⚙",UDim2.new(1,-100,0,56),UDim2.fromOffset(28,20),PALETTE.blue)
    optBtn.TextSize=11
    local panel=create("Frame",main,{Name="ExportPanel",AnchorPoint=Vector2.new(1,0),Position=UDim2.new(1,-16,0,132),Size=UDim2.fromOffset(340,200),
        BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,Visible=false,ZIndex=30})
    corner(panel,10)
    create("UIStroke",panel,{Color=PALETTE.greenDark,Thickness=1})
    local function runExport(onlySelected)
        if busy or closed or RUM.V11.exporting or RUM.V11.testsRunning or (V7.rec and (V7.rec.active or V7.rec.finalizing)) or (V7.fs and V7.fs.phase~="idle") then updateStatus("Đang bận. Dừng REC và chờ tác vụ kết thúc rồi xuất.",true);return end
        if not onlySelected then SC.selectAll() end
        if #SC.selected()==0 then updateStatus("Chưa chọn nội dung để xuất.",true);return end
        panel.Visible=false
        RUM.V11.exporting=true
        task.spawn(function()
            local ok,res=pcall(SC.runSelected,function() while busy and not closed do task.wait(0.25) end end,
                function(id,label) SC.setStage("export: "..id);updateStatus("Đang xuất: "..label.."...") end)
            RUM.V11.exporting=false
            SC.setStage("idle")
            if closed then return end
            if not ok or type(res)~="table" then updateStatus("Xuất thất bại. Xem Debug.",true);return end
            local okN=0
            for _,r in ipairs(res) do
                if r.ok then okN=okN+1;log("INFO","Export "..r.id..": OK "..r.note) else log("WARN","Export "..r.id..": KHÔNG THÀNH CÔNG — "..r.note) end
            end
            pcall(RUM.State.request,true)
            updateStatus(("Xuất xong: %d/%d mục thành công · tất cả gộp vào 1 thư mục %s.%s"):format(okN,#res,RUM.Storage.folderName,okN<#res and " Mục lỗi xem Debug." or ""),okN<#res)
        end)
    end
    local function rebuild()
        for _,o in ipairs(panel:GetChildren()) do
            if o:IsA("GuiObject") and o.Name=="ExItem" then o:Destroy() end
        end
        local y=8
        local t=textLabel(panel,"TÙY CHỈNH (EXPORT mặc định đã lấy hết, không cần mở bảng này)",UDim2.fromOffset(12,y),UDim2.new(1,-24,0,32),{Font=Enum.Font.GothamBold,TextSize=11})
        t.Name="ExItem"
        y=y+38
        for _,id in ipairs(SC.order) do
            local ex=SC.exporters[id]
            local on_=SC.selection[id]
            local b=button(panel,(on_ and "☑  " or "☐  ")..ex.label,UDim2.fromOffset(10,y),UDim2.new(1,-20,0,26),on_ and PALETTE.greenDark or PALETTE.blue)
            b.Name="ExItem";b.TextSize=11;b.TextXAlignment=Enum.TextXAlignment.Left
            create("UIPadding",b,{PaddingLeft=UDim.new(0,8)})
            on(b.MouseButton1Click,function()
                SC.toggle(id)
                rebuild()
            end)
            y=y+30
        end
        local mb=button(panel,"Chế độ bản quét: "..exportMode:upper()..(exportMode=="full" and " (giữ mọi bản ghi)" or " (tóm tắt lớp đồ họa)"),UDim2.fromOffset(10,y),UDim2.new(1,-20,0,26),PALETTE.blue)
        mb.Name="ExItem";mb.TextSize=10
        on(mb.MouseButton1Click,function()
            if busy or closed then return end
            exportMode=(exportMode=="full") and "compact" or "full"
            rebuild()
        end)
        y=y+34
        local go=button(panel,"XUẤT CHỈ MỤC ĐÃ CHỌN",UDim2.fromOffset(10,y),UDim2.new(1,-100,0,30),PALETTE.greenDark)
        go.Name="ExItem";go.TextSize=12
        local cl=button(panel,"ĐÓNG",UDim2.new(1,-84,0,y),UDim2.fromOffset(74,30),PALETTE.blue)
        cl.Name="ExItem";cl.TextSize=11
        on(cl.MouseButton1Click,function() panel.Visible=false end)
        on(go.MouseButton1Click,function() runExport(true) end)
        panel.Size=UDim2.fromOffset(340,y+42)
    end
    on(exportBtn.MouseButton1Click,function()
        if closed then return end
        runExport(false)
    end)
    on(optBtn.MouseButton1Click,function()
        if closed then return end
        if panel.Visible then panel.Visible=false else rebuild();panel.Visible=true end
    end)
end

-- ======================= V10 UNIFIED UI: SYSTEM (cau hinh, luu tru, dong bo, tu kiem tra) =======================
do
    local function clipText(s,n) s=tostring(s or "");if #s>n then return s:sub(1,n-1).."…" end;return s end
    local function newCards(frame,tag,startOrder)
        for _,obj in ipairs(frame:GetChildren()) do
            if obj:IsA("GuiObject") and obj.Name==tag then obj:Destroy() end
        end
        local order=startOrder
        return function(title,rows)
            order=order+1
            local f=create("Frame",frame,{Name=tag,Size=UDim2.new(1,-2,0,32+#rows*24),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=order})
            corner(f,8)
            create("UIStroke",f,{Color=PALETTE.border,Thickness=1})
            textLabel(f,title,UDim2.fromOffset(10,5),UDim2.new(1,-20,0,20),{Font=Enum.Font.GothamBold,TextSize=13})
            for i,r in ipairs(rows) do
                local y=28+(i-1)*24
                local right=0
                local bts=r.btns or {}
                for j=#bts,1,-1 do
                    local bt=bts[j]
                    local b=button(f,bt.label,UDim2.new(1,-(right+8+bt.w),0,y+1),UDim2.fromOffset(bt.w,20),bt.color or PALETTE.blue)
                    b.TextSize=10
                    b.MouseButton1Click:Connect(function()
                        if closed then return end
                        local ok,err=xpcall(bt.fn,scannerTrace)
                        if not ok then log("ERROR","System: "..tostring(err)) end
                        if UIX.render[UIX.mode] then pcall(UIX.render[UIX.mode]) end
                    end)
                    right=right+bt.w+4
                end
                textLabel(f,r.text,UDim2.fromOffset(10,y),UDim2.new(1,-(20+right),0,22),{TextSize=10,TextColor3=r.color or PALETTE.text})
            end
        end
    end
    local function yn(v) return v and "có" or "không" end

    UIX.render.sys=function()
        if closed or UIX.mode~="sys" then return end
        local card=newCards(sysFrame,"SysCard",0)
        local CF=RUM.Config
        local sc,po,ai=CF.ns.scanner,CF.ns.policy,CF.ns.ai
        card("CẤU HÌNH DÙNG CHUNG · "..CF.file,{
            {text=("Scanner: lịch sử %d lần · ngân sách %d bản ghi · tự lưu %ds"):format(sc.maxHistory,sc.historyRecordBudget,sc.autoSaveSeconds)},
            {text=("Chính sách: RUM %d%% · AI %d%% · quy trình nghiêm ngặt %s"):format(math.floor(po.rumShare*100+0.5),math.floor(po.aiShare*100+0.5),yn(po.strictFlow))},
            {text=("AI: %s · ngân sách %d byte · Analyst %d%% / Developer %d%% / Reviewer %d%% · sửa tối đa %d vòng"):format(ai.mode,ai.sessionByteBudget,math.floor(ai.share.analyst*100+0.5),math.floor(ai.share.developer*100+0.5),math.floor(ai.share.reviewer*100+0.5),ai.maxFixRounds)},
            {text="Nạp: "..(#CF.report>0 and table.concat(CF.report,", ") or "mặc định (chưa có file cấu hình)"),color=PALETTE.muted,btns={
                {label="LƯU",w=44,color=PALETTE.greenDark,fn=function()
                    local ok,err=CF.save();updateStatus(ok and ("Đã ghi "..CF.file) or ("Không ghi được: "..tostring(err)),not ok)
                end},
                {label="NẠP LẠI",w=60,fn=function()
                    CF.load();if V10 then V10.config=CF.ns.ai end;updateStatus("Đã nạp lại cấu hình (ngân sách/chính sách áp dụng từ lượt sau; giới hạn lịch sử áp dụng khi khởi động lại).")
                end},
                {label="MẶC ĐỊNH",w=64,fn=function()
                    CF.reset("scanner");CF.reset("policy");CF.reset("ai");updateStatus("Đã đặt cấu hình về mặc định (chưa ghi file).")
                end},
            }},
        })
        local S,T=RUM.Storage,RUM.State
        local caps=S.caps()
        card("LƯU TRỮ · TRẠNG THÁI",{
            {text=("File API: ghi %s · đọc %s · kiểm tra %s · append %s · xoá %s"):format(yn(caps.write),yn(caps.read),yn(caps.exists),yn(caps.append),yn(caps.delete)),color=S.available() and PALETTE.green or PALETTE.amber},
            {text=("Đã ghi %d file / %d byte · đọc %d · lỗi %d"):format(S.stats.writes,S.stats.bytesWritten,S.stats.reads,S.stats.failures),color=S.stats.failures>0 and PALETTE.amber or PALETTE.text},
            {text="Lỗi gần nhất: "..tostring(S.stats.lastError or T.lastError or "không"),color=PALETTE.muted},
            {text=("State: %s · %d lần lưu · module: %s"):format(T.file(),T.saves,table.concat(T.order,", ")),btns={
                {label="LƯU NGAY",w=64,color=PALETTE.greenDark,fn=function()
                    local ok,err=T.saveAll("manual");updateStatus(ok and "Đã lưu tiến độ." or ("Không lưu được: "..tostring(err)),not ok)
                end},
            }},
            {text="Bảo mật: mọi file ghi qua Storage đều bị che API key; file key tách riêng ngoài source/log/xuất.",color=PALETTE.muted},
        })
        local B,M=RUM.Bus,RUM.Metrics
        local evs={}
        for k,v in pairs(B.counts) do if k:sub(1,2)~="__" then evs[#evs+1]=k.."="..v end end
        table.sort(evs)
        local masterScans=masterDb and masterDb.scans and #masterDb.scans or 0
        card("ĐỒNG BỘ QUY TRÌNH · TÀI NGUYÊN",{
            {text="Sự kiện: "..(#evs>0 and table.concat(evs,", ") or "chưa có").."  ·  lỗi handler: "..tostring(B.lastError or "không")},
            {text=("RUM %d thao tác · AI %d lượt · AI %.0f%% (mục tiêu ≤ %d%%)"):format(M.rum,M.ai,M.aiShare()*100,math.floor(RUM.Config.ns.policy.aiShare*100+0.5)),color=M.aiShare()>RUM.Config.ns.policy.aiShare and PALETTE.amber or PALETTE.green},
            {text=("Bộ nhớ Lua: %.1f MB · lịch sử quét %d/%d · log %d · Master DB %d lần quét"):format(collectgarbage("count")/1024,#histories,MAX_HISTORY,#logs,masterScans),color=PALETTE.muted},
            {text=("Auto-save mỗi %ds và khi đóng cửa sổ; hết hạn mức AI sẽ lưu tiến độ ngay."):format(RUM.Config.ns.scanner.autoSaveSeconds),color=PALETTE.muted},
        })
    end


-- ======================= V10.7 UI: QUAN SAT GIAO TIEP RUNTIME (Explorer, tim kiem, remote, dong thoi gian) =======================
do
    local function clipText(s,n) s=tostring(s or "");if #s>n then return s:sub(1,n-1).."…" end;return s end
    local function seg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
    local function newCards(frame,tag,startOrder)
        for _,obj in ipairs(frame:GetChildren()) do
            if obj:IsA("GuiObject") and obj.Name==tag then obj:Destroy() end
        end
        local order=startOrder
        return function(title,rows)
            order=order+1
            local f=create("Frame",frame,{Name=tag,Size=UDim2.new(1,-2,0,32+#rows*22),BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,LayoutOrder=order})
            corner(f,8)
            create("UIStroke",f,{Color=PALETTE.border,Thickness=1})
            textLabel(f,title,UDim2.fromOffset(10,5),UDim2.new(1,-20,0,20),{Font=Enum.Font.GothamBold,TextSize=13})
            for i,r in ipairs(rows) do
                local y=28+(i-1)*22
                if r.click then
                    local b=button(f,r.text,UDim2.fromOffset(6,y),UDim2.new(1,-12,0,20),PALETTE.panel)
                    b.TextSize=10;b.TextXAlignment=Enum.TextXAlignment.Left
                    if r.color then b.TextColor3=r.color end
                    b.MouseButton1Click:Connect(function() if not closed then pcall(r.click) end end)
                elseif r.spark then
                    textLabel(f,r.text,UDim2.fromOffset(10,y),UDim2.new(0.5,-12,0,20),{TextSize=10,TextColor3=r.color or PALETTE.text})
                    local n=#r.spark
                    local lo,hi=math.huge,-math.huge
                    for _,v in ipairs(r.spark) do if v<lo then lo=v end if v>hi then hi=v end end
                    local span=(hi>lo) and (hi-lo) or 1
                    local bw=0.48/math.max(n,1)
                    for j,v in ipairs(r.spark) do
                        local h=2+math.floor(((v-lo)/span)*16)
                        create("Frame",f,{Position=UDim2.new(0.5+(j-1)*bw,0,0,y+(18-h)),Size=UDim2.new(bw*0.8,0,0,h),BackgroundColor3=r.color or PALETTE.green,BorderSizePixel=0})
                    end
                else
                    textLabel(f,r.text,UDim2.fromOffset(10,y),UDim2.new(1,-20,0,20),{TextSize=10,TextColor3=r.color or PALETTE.text})
                end
            end
        end
    end
    local function ensureBox()
        local frame=UIX.obsFrame
        if UIX.obsBox and UIX.obsBox.Parent==frame then return end
        local b=create("TextBox",frame,{Name="ObsSearch",PlaceholderText="Tìm đối tượng: tên, class:Part, prop:..., changed — hoặc lọc Remote: spy remote:buy failed arg:sword — rồi Enter",Text="",ClearTextOnFocus=false,Size=UDim2.new(1,-2,0,28),
            BackgroundColor3=PALETTE.subpanel,BorderSizePixel=0,TextColor3=PALETTE.text,PlaceholderColor3=PALETTE.muted,Font=Enum.Font.Gotham,TextSize=11,
            TextXAlignment=Enum.TextXAlignment.Left,ClipsDescendants=true,LayoutOrder=0})
        corner(b,6)
        create("UIPadding",b,{PaddingLeft=UDim.new(0,8)})
        UIX.obsBox=b
        b.FocusLost:Connect(function()
            if closed then return end
            UIX.obsQuery=b.Text
            pcall(UIX.render.obs)
        end)
    end
    UIX.render.obs=function()
        if closed or UIX.mode~="obs" then return end
        ensureBox()
        local frame=UIX.obsFrame
        local u=V9.last and V9.last.unified
        local it=u and u.intel
        local card=newCards(frame,"ObsCard",10)
        if not it then
            card("QUAN SÁT GIAO TIẾP RUNTIME",{
                {text="Chưa có kết quả. SCAN rồi REC để có telemetry; phân tích tự chạy sau đó.",color=PALETTE.amber},
                {text="Mọi cờ ở đây là giả thuyết quan sát phía client, không chứng minh logic server.",color=PALETTE.muted}})
            return
        end
        do
            local V11=RUM.V11
            if V11 then
                local rr={}
                local si=V11.sessionInfo()
                rr[#rr+1]={text=clipText(("Chế độ: %s%s · phiên %s · %s · bắt đầu %s%s"):format(V11.mode,V11.compatReason and (" ("..tostring(V11.compatReason)..")") or "",tostring(si.id),si.state=="active" and "đang chạy" or "đã kết thúc",tostring(si.startedUtc),si.endedUtc and (" · kết thúc "..tostring(si.endedUtc)) or ""),104),
                    color=V11.enabled and PALETTE.green or PALETTE.amber}
                local segTxt={}
                for i=math.max(1,#si.segments-3),#si.segments do local g=si.segments[i];segTxt[#segTxt+1]=(g.kind..(g.active and "…" or "")..(g.seconds and (" "..g.seconds.."s") or "")) end
                rr[#rr+1]={text=clipText(("Quét %d lần · đoạn gần nhất: %s"):format(si.scans,#segTxt>0 and table.concat(segTxt,", ") or "chưa có"),104),color=PALETTE.muted}
                local rg=V11.regression
                if rg and rg.status~="NOT_RUN" then rr[#rr+1]={text=clipText(rg.error and ("Hồi quy LỖI: "..tostring(rg.error)) or ("Hồi quy V10.9: PASS %d · FAIL %d · SKIP %d%s"):format(rg.pass or 0,rg.fail or 0,rg.skip or 0,(rg.failed and #rg.failed>0) and (" · "..table.concat(rg.failed,"; ")) or ""),104),color=(rg.error or (rg.fail or 0)>0) and PALETTE.red or PALETTE.green}
                else rr[#rr+1]={text="Hồi quy: chưa chạy; chỉ chạy khi bấm tự kiểm tra.",color=PALETTE.muted} end
                if V11.rolledBack then rr[#rr+1]={text=clipText("ĐÃ QUAY VỀ CHẾ ĐỘ V10.9: "..V11.rolledBack,104),color=PALETTE.red} end
                local le=V11.lastExport
                if le then
                    rr[#rr+1]={text=("Xuất V11 lúc %s: %s"):format(tostring(le.at),le.ok and "TẤT CẢ ĐÃ XÁC MINH" or "CÓ TỆP KHÔNG XÁC MINH"),color=le.ok and PALETTE.green or PALETTE.red}
                    for _,f in ipairs(le.files or {}) do rr[#rr+1]={text=clipText(("%s %s%s"):format(f.status=="VERIFIED" and "✓" or "✗",tostring(f.name):gsub("^RUM_V11_%d+_[^_]+_",""),f.error and (" — "..tostring(f.error)) or (f.bytes and (" · "..f.bytes.." byte") or "")),104),color=f.status=="VERIFIED" and PALETTE.green or PALETTE.red} end
                else rr[#rr+1]={text="Chưa xuất V11. Bấm EXPORT, chọn mục V11.",color=PALETTE.muted} end
                local sc=it.sessionCompare
                if sc then
                    rr[#rr+1]={text=clipText(("So sánh phiên: %s%s"):format(tostring(sc.status),sc.totals and (" · mới "..sc.totals.new.." · thiếu "..sc.totals.missing.." · đổi "..sc.totals.changed) or ""),104),color=(sc.totals and (sc.totals.new+sc.totals.missing+sc.totals.changed)>0) and PALETTE.amber or PALETTE.muted}
                    for i,c in ipairs(sc.changed or {}) do if i<=3 then rr[#rr+1]={text=clipText(seg(c.remote)..": "..table.concat(c.changes,"; "),104),color=PALETTE.amber} end end
                end
                do
                    rr[#rr+1]={text=("Che dữ liệu nhạy cảm khi xuất: %s (bấm để đổi). Nhật ký thô trên đĩa không bị che."):format(V11.redactExport and "BẬT" or "TẮT"),color=V11.redactExport and PALETTE.green or PALETTE.amber,
                        click=function() V11.redactExport=not V11.redactExport;pcall(UIX.render.obs) end}
                    local le2=V11.lastExport
                    if le2 and le2.completeness then
                        local cpl=le2.completeness
                        rr[#rr+1]={text=clipText(("Dữ liệu gốc: %s%s"):format(cpl.intact and "NGUYÊN VẸN" or "KHÔNG nguyên vẹn",(not cpl.intact) and (" — "..table.concat(cpl.reasons or {},"; ")) or ""),104),color=cpl.intact and PALETTE.green or PALETTE.amber}
                    end
                    if le2 and le2.benchmark and le2.benchmark.live then
                        local lv=le2.benchmark.live
                        rr[#rr+1]={text=clipText(("Benchmark: bắt được %s · ghi %s µs/lần (tối đa %s) · khung hình tối đa %s ms · >50ms: %s lần"):format(lv.captureRate and (math.floor(lv.captureRate*1000)/10).."%" or "?",tostring(lv.recordCostAvgMicros or "?"),tostring(lv.recordCostMaxMicros or "?"),tostring(lv.frameMaxMs or "?"),tostring(lv.framesOver50ms or 0)),104),color=PALETTE.muted}
                    end
                    if le2 and le2.behavior then
                        local bm=le2.behavior
                        rr[#rr+1]={text=clipText(("Hành vi script: %d chức năng · %d tin cậy cao · %d có chu kỳ · đã chạy đo được %d · chạy chưa đo %d · chưa chạy %d"):format(bm.functions or 0,bm.highConfidence or 0,bm.periodic or 0,bm.matrix and bm.matrix.exercised_measured or 0,bm.matrix and bm.matrix.exercised_unmeasured or 0,bm.matrix and bm.matrix.not_exercised or 0),104),color=PALETTE.muted}
                    end
                    local rf=le2 and le2.reference
                    if rf and rf.status=="COMPARED" then
                        rr[#rr+1]={text=clipText(("So với nhật ký chuẩn: khớp %s%% · thiếu %d · ngoài dự kiến %d · lệch %d"):format(tostring(math.floor((rf.conformance or 0)*100)),rf.totals.missing,rf.totals.unexpected,rf.totals.deviations),104),color=(rf.totals.missing+rf.totals.deviations>0) and PALETTE.amber or PALETTE.green}
                    else rr[#rr+1]={text="Chưa có nhật ký chuẩn (RUM_V11_REFERENCE_<PlaceId>.json) để đối chiếu.",color=PALETTE.muted} end
                    rr[#rr+1]={text=V11.refBusy and "Đang lưu nhật ký chuẩn…" or ("Lưu phiên này làm nhật ký chuẩn"..(V11.refMsg and (" — "..clipText(V11.refMsg,70)) or "")),color=PALETTE.green,
                        click=function()
                            if V11.refBusy then return end
                            V11.refBusy=true;V11.refMsg=nil
                            task.spawn(function()
                                local okP,ok2,msg=pcall(V11.saveReference)
                                V11.refMsg=okP and tostring(msg) or ("lỗi: "..tostring(ok2))
                                V11.refBusy=false
                                pcall(UIX.render.obs)
                            end)
                            pcall(UIX.render.obs)
                        end}
                end
                do
                    local function tog(v) return v and "BẬT" or "TẮT" end
                    rr[#rr+1]={text=("Hook callback OnClientInvoke: %s (bấm để đổi; có hiệu lực từ lần REC kế tiếp; xâm lấn hơn vì hook hàm callback của game)"):format(tog(V11.hookInvokeCb)),color=V11.hookInvokeCb and PALETTE.amber or PALETTE.muted,
                        click=function() V11.hookInvokeCb=not V11.hookInvokeCb;pcall(UIX.render.obs) end}
                    rr[#rr+1]={text=("Gom tham số trùng trong Remote_Raw (compact, cần Remote_ArgsTable.json để đọc): %s (bấm để đổi)"):format(tog(V11.compactRaw)),color=V11.compactRaw and PALETTE.amber or PALETTE.muted,
                        click=function() V11.compactRaw=not V11.compactRaw;pcall(UIX.render.obs) end}
                    local dos=V11.lastDossier
                    if not dos or not dos.cards then
                        rr[#rr+1]={text=V11.dosBusy and "Đang phân tích remote…" or ("Hồ sơ từng remote: chưa có — bấm để phân tích"..(V11.dosMsg and (" — "..clipText(V11.dosMsg,60)) or "")),color=PALETTE.green,
                            click=function()
                                if V11.dosBusy then return end
                                V11.dosBusy=true
                                task.spawn(function()
                                    local okP,ok2,msg=pcall(V11.buildDossier)
                                    V11.dosMsg=okP and tostring(msg) or ("lỗi: "..tostring(ok2))
                                    V11.dosBusy=false
                                    pcall(UIX.render.obs)
                                end)
                                pcall(UIX.render.obs)
                            end}
                    else
                        local FILT={"all","dynamic","deps","anomaly","rate","schema"}
                        local FNAME={all="tất cả",dynamic="tham số động",deps="có phụ thuộc",anomaly="có bất thường/lệch baseline",rate="có cooldown",schema="schema đổi"}
                        V11.dFilter=V11.dFilter or "all"
                        local function match(cd)
                            local f=V11.dFilter
                            if f=="all" then return true end
                            if f=="dynamic" then return cd.parameters and cd.parameters.dynamicPaths and #cd.parameters.dynamicPaths>0 end
                            if f=="deps" then return (cd.dependsOn and #cd.dependsOn>0) or (cd.unlocks and #cd.unlocks>0) or (cd.stateConditions and #cd.stateConditions>0) end
                            if f=="anomaly" then return (cd.distribution and cd.distribution.anomalies and #cd.distribution.anomalies>0) or (cd.baseline and cd.baseline.deviations and #cd.baseline.deviations>0) end
                            if f=="rate" then return cd.rateLimit~=nil end
                            if f=="schema" then return cd.schemaChanges~=nil end
                            return true
                        end
                        local idx={}
                        for i,cd in ipairs(dos.cards) do if match(cd) then idx[#idx+1]=i end end
                        V11.selRemote=math.max(1,math.min(V11.selRemote or 1,math.max(1,#idx)))
                        rr[#rr+1]={text=("Hồ sơ remote: %d thẻ · bộ lọc: %s (bấm để đổi) · %d khớp"):format(#dos.cards,FNAME[V11.dFilter] or "?",#idx),color=PALETTE.muted,
                            click=function()
                                local k=1
                                for i,f in ipairs(FILT) do if f==V11.dFilter then k=i end end
                                V11.dFilter=FILT[k%#FILT+1];V11.selRemote=1
                                pcall(UIX.render.obs)
                            end}
                        local cd=idx[1] and dos.cards[idx[V11.selRemote]]
                        if cd then
                            rr[#rr+1]={text=clipText(("◀ ▶ [%d/%d] %s — vai trò: %s (%s) · gọi %d, đo được %d%s"):format(V11.selRemote,#idx,tostring(cd.remote),tostring(cd.role and cd.role.role),tostring(cd.role and cd.role.confidence),cd.calls or 0,cd.measured or 0,cd.functionGuess and (" · gợi ý: "..cd.functionGuess) or ""),104),color=PALETTE.text,
                                click=function() V11.selRemote=V11.selRemote%#idx+1;pcall(UIX.render.obs) end}
                            local ps={}
                            for _,p in ipairs(cd.parameters and cd.parameters.params or {}) do if #ps<6 then ps[#ps+1]=p.path..":"..tostring(p.role)..(p.dynamic and "⚠" or "") end end
                            if #ps>0 then rr[#rr+1]={text=clipText("Tham số: "..table.concat(ps,"  ")..((cd.parameters and cd.parameters.replayableExact==false) and "  — có tham số động, không replay nguyên xi" or ""),104),color=PALETTE.muted} end
                            local cy=cd.cycle or {}
                            rr[#rr+1]={text=clipText(("Chu trình: %s%s · đổi state %s%s"):format(tostring(cy.kind),cy.period and (" ~"..cy.period.."s") or "",cd.successRate and (math.floor(cd.successRate*100).."%") or "?",
                                cd.rateLimit and (" · cooldown "..(cd.rateLimit.cooldownCandidate and (cd.rateLimit.cooldownCandidate.between[1].."–"..cd.rateLimit.cooldownCandidate.between[2].."s") or ("≥"..tostring(cd.rateLimit.minSuccessInterval).."s"))) or ""),104),color=PALETTE.muted}
                            local rp=cd.requestResponse
                            if rp and ((rp.responses and #rp.responses>0) or rp.invoke) then
                                local t1=rp.responses and rp.responses[1]
                                rr[#rr+1]={text=clipText("Phản hồi: "..(t1 and (tostring(t1.remote).." (trễ ~"..tostring(t1.medianLatency).."s, "..t1.hits.." lần)") or "").. (rp.invoke and (" · InvokeServer trả về "..rp.invoke.withReturn.." lần"..(rp.invoke.medianSeconds and (", ~"..rp.invoke.medianSeconds.."s") or "")) or ""),104),color=PALETTE.muted}
                            end
                            if (cd.dependsOn and #cd.dependsOn>0) or (cd.unlocks and #cd.unlocks>0) or (cd.stateConditions and #cd.stateConditions>0) then
                                local d=cd.dependsOn and cd.dependsOn[1]
                                local u=cd.unlocks and cd.unlocks[1]
                                local sc=cd.stateConditions and cd.stateConditions[1]
                                rr[#rr+1]={text=clipText("Phụ thuộc: "..(d and ("sau "..tostring(d.from).." ("..math.floor(d.support*100).."%) ") or "")..(u and ("→ trước "..tostring(u.to).." ") or "")..(sc and (" · cần "..tostring(sc.key)..sc.op..tostring(sc.threshold)) or ""),104),color=PALETTE.muted}
                            end
                            local vo=cd.valueToOutcome and cd.valueToOutcome[1]
                            if vo then rr[#rr+1]={text=clipText("Giá trị→kết quả: "..tostring(vo.path)..(vo.thresholdCandidate and (" "..vo.thresholdCandidate.op.." "..tostring(vo.thresholdCandidate.value)) or " (giá trị quyết định kết quả)"),104),color=PALETTE.amber} end
                            local an=cd.distribution and cd.distribution.anomalies and cd.distribution.anomalies[1]
                            if an then rr[#rr+1]={text=clipText("Bất thường: "..tostring(an.kind).." @ "..tostring(an.path).." — "..tostring(an.basis),104),color=PALETTE.amber} end
                            local bl=cd.baseline
                            if bl and bl.deviations and #bl.deviations>0 then rr[#rr+1]={text=clipText("So với baseline "..tostring(bl.priorSessions).." phiên: "..bl.deviations[1],104),color=PALETTE.amber} end
                            local sv=cd.schemaChanges and cd.schemaChanges[1]
                            if sv then rr[#rr+1]={text=clipText(("Schema đổi [%s]: %s %s"):format(tostring(sv.severity),tostring(sv.change),tostring(sv.path)),104),color=PALETTE.red} end
                            local cl=cd.callers and cd.callers.callers and cd.callers.callers[1]
                            if cl then rr[#rr+1]={text=clipText(("Nguồn gọi: %s (%d%%)%s"):format(tostring(cl.script),math.floor((cl.share or 0)*100),cd.callers.multipleCallers and " · có nhiều nguồn" or ""),104),color=PALETTE.muted} end
                            -- fuzz: hien thi nut bam thu cong & trang thai tu chay
                            local al=V11.fuzzAllow
                            if al and (al.allowAll or (al.remotes and al.remotes[cd.remote])) then
                                local armed=V11.fuzzConfirm and (os.clock()-V11.fuzzConfirm)<6
                                rr[#rr+1]={text=V11.fuzzBusy and "Fuzz/Replay đang chạy…" or (armed and "BẤM LẦN NỮA để chạy lại Fuzz/Replay ngay" or ("Fuzz/Replay remote này (tối đa "..al.maxVariants.." biến thể): bấm 2 lần để chạy lại")),color=PALETTE.red,
                                    click=function()
                                        if V11.fuzzBusy then return end
                                        if not (V11.fuzzConfirm and (os.clock()-V11.fuzzConfirm)<6) then V11.fuzzConfirm=os.clock();pcall(UIX.render.obs);return end
                                        V11.fuzzConfirm=nil
                                        task.spawn(function()
                                            local okP,ok2,msg=pcall(V11.runFuzz,cd.remote)
                                            V11.fuzzMsg=okP and tostring(msg) or ("lỗi: "..tostring(ok2))
                                            pcall(UIX.render.obs)
                                        end)
                                        pcall(UIX.render.obs)
                                    end}
                            end
                        else rr[#rr+1]={text="Không có remote khớp bộ lọc.",color=PALETTE.muted} end
                    end
                    rr[#rr+1]={text=clipText(V11.fuzzAllow and ("Auto-Fuzz/Replay: BẬT (Tất cả Remote)."..(V11.fuzzMsg and (" Gần nhất: "..V11.fuzzMsg) or " Đang chờ mẫu Remote từ game...")) or "Fuzz/replay: TẮT",104),color=V11.fuzzAllow and PALETTE.green or PALETTE.muted}
                end
                if V11.lastExport then
                    local le=V11.lastExport
                    local vf=le.functionVerification
                    if vf then
                        rr[#rr+1]={text=clipText(("Xác minh chức năng: %d hoạt động thật · %d luôn thất bại · %d chưa đủ mẫu · %d đã gọi chưa đo được · %d chưa gọi"):format(
                            vf.VERIFIED_WORKING or 0,vf.VERIFIED_FAILING or 0,vf.INSUFFICIENT_SAMPLES or 0,vf.CALLED_NOT_VERIFIED or 0,vf.NOT_CALLED or 0),104),color=PALETTE.muted}
                    end
                end
                card("V11 — PHIÊN · HỒI QUY · XUẤT TỆP · SO SÁNH PHIÊN",rr)
            end
        end
        do
            local fs=V7.fs
            local rr={}
            if fs and #fs.steps>0 then
                for _,s in ipairs(fs.steps) do
                    rr[#rr+1]={text=clipText(("%s %s%s"):format(s.status=="done" and "✓" or (s.status=="failed" and "✗" or "…"),tostring(s.name),(s.detail and s.detail~="") and (" — "..tostring(s.detail)) or ""),104),
                        color=s.status=="done" and PALETTE.green or (s.status=="failed" and PALETTE.red or PALETTE.amber)}
                end
                if fs.reportFile then rr[#rr+1]={text=clipText("Báo cáo: "..tostring(fs.reportFile),104),color=fs.complete and PALETTE.green or PALETTE.amber} end
                if fs.phase=="idle" and fs.complete==false then rr[#rr+1]={text="CHƯA HOÀN TẤT: ghi chưa được xác minh đầy đủ hoặc có bước lỗi.",color=PALETTE.red} end
            else rr[1]={text="FULL SCAN: bấm để quét rồi ghi gameplay; bấm ■ KẾT THÚC để xác minh ghi → phân tích → báo cáo.",color=PALETTE.muted} end
            card("FULL SCAN — QUÉT → GHI → PHÂN TÍCH → BÁO CÁO",rr)

            rr={}
            local vf=it.verify
            if vf and vf.status and vf.status~="NOT_RUN" then
                local fd=vf.found or {}
                rr[#rr+1]={text=("Xác minh ghi: %s%s"):format(tostring(vf.status),vf.status=="VERIFIED" and " — đã đọc lại tệp, số lượng và thứ tự khớp" or " — KHÔNG được xem là đủ dữ liệu"),
                    color=vf.status=="VERIFIED" and PALETTE.green or (vf.status=="INCOMPLETE" and PALETTE.red or PALETTE.amber)}
                if vf.expected then rr[#rr+1]={text=("Đối chiếu: dòng %s/%s · gọi ra %s/%s · không đọc được %s · sai thứ tự %s · trùng %s · hụt mã %s"):format(tostring(fd.lines),tostring(vf.expected.lines),tostring(fd.out),tostring(vf.expected.out),tostring(fd.parseErrors),tostring(fd.orderViolations),tostring(fd.dups),tostring(fd.gaps)),color=PALETTE.muted} end
                for i,r in ipairs(vf.reasons or {}) do if i<=3 then rr[#rr+1]={text=clipText(("[%s] %s"):format(tostring(r.code),tostring(r.detail)),104),color=PALETTE.amber} end end
            else rr[#rr+1]={text="Chưa xác minh ghi. Việc này chạy khi dừng REC hoặc bấm ■ KẾT THÚC của FULL SCAN.",color=PALETTE.muted} end
            local dk=it.disk
            if dk then
                rr[#rr+1]={text=("Đĩa→phân tích: RAM %d · đĩa %d gọi ra · khớp %d · CHỈ trên đĩa %d (đã đưa vào phân tích) · trùng %d · sai thứ tự %d%s"):format(dk.ram or 0,dk.diskOut or 0,dk.matched or 0,dk.diskOnly or 0,dk.dupDropped or 0,dk.orderViolations or 0,(dk.truncated or 0)>0 and (" · cắt "..dk.truncated) or ""),color=PALETTE.text}
                rr[#rr+1]={text="Bản ghi chỉ có trên đĩa chưa có kết quả đo state: dùng cho nhật ký/tham số/chuỗi, không làm bằng chứng nhân quả.",color=PALETTE.muted}
            end
            card("VERIFIED RECORDING & DISK-TO-ANALYSIS",rr)

            rr={}
            local se=it.schemaEvolution
            if se then
                rr[#rr+1]={text=("Cấu trúc tham số: %s · %d remote%s"):format(tostring(se.status),se.remotes or 0,se.versionChanged and " · KHÁC PHIÊN BẢN GAME" or ""),color=(se.changeTotal or 0)>0 and PALETTE.amber or PALETTE.text}
                if se.note then rr[#rr+1]={text=clipText(se.note,104),color=PALETTE.muted} end
                for i,e in ipairs(se.changes or {}) do if i<=5 then rr[#rr+1]={text=clipText(("%s %s: %s %s→%s"):format(seg(e.remote),tostring(e.path),e.change,tostring(e.before or "-"),tostring(e.after or "-")),104),color=PALETTE.amber} end end
                local w=se.withinSession
                if w and w.status=="OBSERVED" then rr[#rr+1]={text=("Trong phiên (nửa đầu vs nửa sau): %d thay đổi"):format(w.changeTotal or 0),color=(w.changeTotal or 0)>0 and PALETTE.amber or PALETTE.muted} end
            else rr[1]={text="Chưa có dữ liệu cấu trúc tham số.",color=PALETTE.muted} end
            card("SCHEMA EVOLUTION — THAY ĐỔI CẤU TRÚC THAM SỐ REMOTE",rr)

            rr={}
            local sm=it.smart
            if sm and sm.status=="OBSERVED_LINKS" and #(sm.links or {})>0 then
                for i,l in ipairs(sm.links) do
                    if i<=6 then rr[#rr+1]={text=clipText(("%s → %s%s · %s %s%s"):format(seg(l.remote),tostring(l.key),l.system and (" → "..tostring(l.system)) or "",l.level,tostring(l.score),#l.downgrades>0 and (" · hạ: "..table.concat(l.downgrades,",")) or ""),104),
                        color=l.level=="HIGH" and PALETTE.green or (l.level=="LOW" and PALETTE.red or PALETTE.amber)} end
                end
                rr[#rr+1]={text=clipText(sm.note or "",104),color=PALETTE.muted}
            else rr[1]={text="Chưa đủ sự kiện state gắn với remote để tính liên kết.",color=PALETTE.muted} end
            card("SMART CORRELATION — ĐIỂM TIN CẬY REMOTE → STATE",rr)

            rr={}
            local ad=it.advisor
            if ad and #(ad.suggestions or {})>0 then
                for i,x in ipairs(ad.suggestions) do if i<=6 then rr[#rr+1]={text=clipText(("(%d) %s: %s"):format(x.priority,tostring(x.target),x.scenario),104),color=x.priority==1 and PALETTE.amber or PALETTE.text} end end
                rr[#rr+1]={text=clipText("Lý do mục đầu: "..tostring(ad.suggestions[1].reason),104),color=PALETTE.muted}
            else rr[1]={text="Chưa có gợi ý (cần dữ liệu REC).",color=PALETTE.muted} end
            card("COVERAGE ADVISOR — NÊN KIỂM THỬ THÊM TÌNH HUỐNG NÀO",rr)

            -- Spy Viewer: tim kiem / loc / xem chi tiet (go: spy remote:buy failed arg:sword ...)
            local qs=tostring(UIX.obsQuery or "")
            local spyQ=qs:match("^%s*spy[%s:]+(.*)$") or (qs:match("^%s*spy$") and "")
            if UIX.spyIt~=it or not UIX.spyRows then
                local all={}
                for _,c in ipairs(V9.allCalls and V9.allCalls(masterDb) or {}) do all[#all+1]=c end
                local dl=RUM.Intel.diskLast
                for _,c in ipairs(dl and dl.calls or {}) do all[#all+1]=c end
                UIX.spyCalls=all
                UIX.spyRows=RUM.Intel.spyIndex(all,3000)
                UIX.spyIt=it
            end
            local hits,total=RUM.Intel.spyFilter(UIX.spyRows,spyQ or "",10)
            rr={}
            for _,h in ipairs(hits) do
                local r=h.row
                local ci=r.ci
                rr[#rr+1]={text=clipText(("#%s t=%s %s %s%s%s%s"):format(tostring(ci),tostring(r.t),seg(r.remote),r.a,r.o and (" → "..tostring(r.o)) or "",r.f and (" ⚠"..r.f) or "",r.src=="disk" and " [đĩa]" or ""),104),
                    color=r.f and PALETTE.red or (r.o=="state_changed" and PALETTE.green or PALETTE.text),
                    click=function() UIX.spySel=ci;pcall(UIX.render.obs) end}
            end
            if #rr==0 then rr[1]={text="Không có lần gọi khớp. Gõ vào ô tìm: spy remote:buy arg:sword outcome:failure changed failed unobserved src:disk state:coins trig:click caller:Shop",color=PALETTE.muted}
            elseif (total or 0)>#rr then rr[#rr+1]={text=("… tổng %d lần gọi khớp, hiển thị %d mới nhất. Gõ \"spy ...\" ở ô tìm để lọc."):format(total,#hits),color=PALETTE.muted} end
            card("SPY VIEWER — "..tostring(#UIX.spyRows).." LẦN GỌI"..(spyQ and spyQ~="" and (" · LỌC: "..clipText(spyQ,30)) or ""),rr)
            if UIX.spySel~=nil then
                local sel
                for _,c in ipairs(UIX.spyCalls or {}) do if c.callIndex==UIX.spySel then sel=c;break end end
                if sel then
                    rr={{text=clipText(("%s:%s · t=%s · %s · %s"):format(tostring(sel.remote),tostring(sel.method),tostring(sel.t),sel.fromDisk and "từ đĩa (không đo kết quả)" or "RAM",sel.observed and "đã đo state" or "chưa đo"),104),color=PALETTE.muted},
                        {text=clipText("Tham số: "..tostring(sel.argsText or ""),104)}}
                    if sel.retText then rr[#rr+1]={text=clipText("Trả về: "..tostring(sel.retText),104)} end
                    if sel.outcome then rr[#rr+1]={text=("Kết quả: %s · trễ %s · cửa sổ %s"):format(tostring(sel.outcome),tostring(sel.latency),tostring(sel.window)),color=PALETTE.muted} end
                    if type(sel.trigger)=="table" then rr[#rr+1]={text=clipText(("Kích hoạt: %s %s (trước %ss)"):format(tostring(sel.trigger.kind),tostring(sel.trigger.label or sel.trigger.path),tostring(sel.trigger.ageSeconds)),104),color=PALETTE.muted} end
                    if type(sel.caller)=="table" then rr[#rr+1]={text=clipText(("Gọi từ: %s:%s"):format(tostring(sel.caller.script or sel.caller.source),tostring(sel.caller.line or "?")),104),color=PALETTE.muted} end
                    local n=0
                    local ks={}
                    for k in pairs(type(sel.stateDiff)=="table" and sel.stateDiff or {}) do ks[#ks+1]=k end
                    table.sort(ks)
                    for _,k in ipairs(ks) do
                        n=n+1
                        if n<=6 then local d=sel.stateDiff[k];rr[#rr+1]={text=clipText(("state %s: %s → %s"):format(tostring(k),tostring(d.before),tostring(d.after)),104),color=PALETTE.green} end
                    end
                    if n>6 then rr[#rr+1]={text=("… %d khóa state nữa"):format(n-6),color=PALETTE.muted} end
                    for i,nt in ipairs(type(sel.notices)=="table" and sel.notices or {}) do if i<=2 and type(nt)=="table" then rr[#rr+1]={text=clipText("Thông báo: "..tostring(nt.kind)..": "..tostring(nt.text),104),color=PALETTE.amber} end end
                    card("CHI TIẾT LẦN GỌI #"..tostring(UIX.spySel),rr)
                end
            end
        end

        local rows={}
        local dq=it.dataQuality
        if dq then rows[#rows+1]={text=("Chất lượng dữ liệu: %s%s"):format(dq.level or "?",dq.score and (" ("..dq.score..")") or ""),color=dq.level=="HIGH" and PALETTE.green or (dq.level=="LOW" and PALETTE.red or PALETTE.amber)} end
        local rt=it.runtime
        if rt and rt.latency then rows[#rows+1]={text=("Độ trễ phản hồi: trung vị %ss · p90 %ss · n=%d"):format(tostring(rt.latency.median),tostring(rt.latency.p90),rt.samples)} end
        if rt and rt.adaptiveWindow then rows[#rows+1]={text=("Cửa sổ quan sát thích nghi: trung vị %ss · kéo dài %d · rút ngắn %d / %d lần"):format(tostring(rt.adaptiveWindow.median),rt.adaptiveWindow.extended,rt.adaptiveWindow.shortened,rt.adaptiveWindow.of)} end
        if rt and rt.windowStillChanging then rows[#rows+1]={text=("Còn đổi khi hết cửa sổ: %d/%d lần"):format(rt.windowStillChanging.n,rt.windowStillChanging.of),color=rt.windowStillChanging.share>=0.3 and PALETTE.amber or PALETTE.text} end
        if rt and rt.unattributedDrift then rows[#rows+1]={text=("Trạng thái trôi giữa các lần gọi: %d/%d"):format(rt.unattributedDrift.mismatches,rt.unattributedDrift.checks),color=rt.unattributedDrift.share>=0.2 and PALETTE.amber or PALETTE.text} end
        if it.integrity then rows[#rows+1]={text=("Toàn vẹn: %s · %d điểm bất nhất quán / %d lần gọi"):format(tostring(it.integrity.score),it.integrity.issueCount,it.integrity.checked)} end
        if it.perf then rows[#rows+1]={text=("Hiệu năng phân tích: %ss · %s KB · %d lần gọi"):format(tostring(it.perf.seconds),tostring(it.perf.memKB),it.perf.calls or 0),color=PALETTE.muted} end
        if #rows==0 then rows[1]={text="Chưa đủ dữ liệu.",color=PALETTE.muted} end
        card("CHẤT LƯỢNG DỮ LIỆU & CỬA SỔ QUAN SÁT",rows)

        rows={}
        local rl=it.reliability
        if rl and rl.status=="OBSERVED_DATA_CHECK" then
            rows[#rows+1]={text=("Độ tin cậy thu thập: %s (%s) · %d đáng tin · %d có điều kiện · %d không đáng tin"):format(tostring(rl.score),rl.level,rl.grades.reliable,rl.grades.qualified,rl.grades.unreliable),
                color=rl.level=="HIGH" and PALETTE.green or (rl.level=="LOW" and PALETTE.red or PALETTE.amber)}
            local ms=rl.missedStateChanges
            if ms and ms.total>0 then
                local k={}
                for i,x in ipairs(ms.keys or {}) do if i<=3 then k[#k+1]=x.key.."×"..x.unattributed end end
                rows[#rows+1]={text=clipText(("Đổi state ngoài cửa sổ mọi lần gọi: %d/%d (%d%%)%s"):format(ms.unattributed,ms.total,math.floor(ms.share*100),#k>0 and (" · "..table.concat(k,", ")) or ""),104),color=ms.share>0.3 and PALETTE.amber or PALETTE.muted}
            end
            local rs={}
            for code,n in pairs(rl.reasons or {}) do rs[#rs+1]=code.."×"..n end
            table.sort(rs)
            if #rs>0 then rows[#rows+1]={text=clipText("Lý do hạ bậc: "..table.concat(rs,", "),104),color=PALETTE.muted} end
            for i,w in ipairs(rl.worstRemotes or {}) do if i<=3 and w.score<1 then rows[#rows+1]={text=clipText(("%s: tin cậy %s (%d lần gọi)"):format(seg(w.remote),tostring(w.score),w.calls),104),color=PALETTE.muted} end end
            for i,a in ipairs(rl.actions or {}) do if i<=3 then rows[#rows+1]={text=clipText("→ "..a.detail,104),color=PALETTE.amber} end end
        else rows[1]={text="Chưa có dữ liệu để chấm độ tin cậy thu thập.",color=PALETTE.muted} end
        card("DATA RELIABILITY — ĐỘ TIN CẬY & BỎ SÓT",rows)

        rows={}
        for i,x in ipairs(it.comm and it.comm.items or {}) do
            if i>10 then break end
            local rmPath=x.remote
            rows[#rows+1]={text=("%s%s · gọi %d · lỗi %d%% · trễ %s · chất lượng %s%s"):format(UIX.obsRemote==rmPath and "▼ " or "▶ ",clipText(seg(x.remote),22),x.calls,math.floor((x.failureRate or 0)*100),x.latencyMedian and (x.latencyMedian.."s") or "—",tostring(x.quality),#x.flags>0 and ("  ⚑ "..table.concat(x.flags,",")) or ""),
                color=#x.flags>0 and PALETTE.amber or PALETTE.text,
                click=function() if UIX.obsRemote==rmPath then UIX.obsRemote=nil else UIX.obsRemote=rmPath end;pcall(UIX.render.obs) end}
        end
        if #rows==0 then rows[1]={text="Chưa có remote nào được quan sát.",color=PALETTE.muted} end
        card("CHẤT LƯỢNG GIAO TIẾP TỪNG REMOTE (nhấn để xem chi tiết · ⚑ = cờ cần xác minh)",rows)
        local ins=UIX.obsRemote and it.remoteInspector and it.remoteInspector[UIX.obsRemote]
        local det=UIX.obsRemote and it.remoteDetails and it.remoteDetails[UIX.obsRemote]
        if ins then
            local function joinCounts(t)
                local l={}
                for k,v in pairs(t or {}) do l[#l+1]=tostring(k).."×"..v end
                table.sort(l)
                return table.concat(l,", ")
            end
            rows={}
            rows[#rows+1]={text=clipText(("%d lần gọi · trễ %s · kết quả: %s · trả về: %s"):format(ins.total,ins.latency and ("trung vị "..tostring(ins.latency.median).."s, p90 "..tostring(ins.latency.p90).."s") or "—",joinCounts(ins.outcomes),joinCounts(ins.returns)),104),color=PALETTE.muted}
            for i,p in ipairs(ins.params or {}) do
                if i<=4 then rows[#rows+1]={text=clipText(("tham số #%d: %s · %d giá trị khác nhau%s%s"):format(p.pos,p.types,p.distinct,p.constant and " (hằng số)" or "",p.min and (" · "..tostring(p.min).."…"..tostring(p.max)) or ""),104)} end
            end
            for i,a in ipairs(ins.argOutcomes or {}) do
                if i<=3 then rows[#rows+1]={text=clipText(("(%s): %d gọi · %d đổi state · %d lỗi"):format(a.args,a.calls,a.changed,a.failed),104),color=PALETTE.muted} end
            end
            if #(ins.keysChanged or {})>0 then
                local k={}
                for i,x in ipairs(ins.keysChanged) do if i<=4 then k[#k+1]=x.key.."×"..x.calls end end
                rows[#rows+1]={text=clipText("Khóa state bị đổi: "..table.concat(k,", "),104)}
            end
            for i,e in ipairs(ins.errors or {}) do if i<=2 then rows[#rows+1]={text=clipText(("Lỗi: %s ×%d"):format(e.text,e.count),104),color=PALETTE.red} end end
            local flt=UIX.obsRFilter or "all"
            rows[#rows+1]={text=("Lọc lịch sử: %s  (nhấn để đổi: tất cả → đổi state → lỗi)"):format(flt=="all" and "TẤT CẢ" or (flt=="changed" and "ĐỔI STATE" or "LỖI")),color=PALETTE.green,
                click=function() UIX.obsRFilter=(flt=="all" and "changed") or (flt=="changed" and "failed") or "all";pcall(UIX.render.obs) end}
            local shown=0
            for i=#ins.history,1,-1 do
                local c=ins.history[i]
                local pass=flt=="all" or (flt=="changed" and c.outcome=="state_changed") or (flt=="failed" and (c.failure or c.outcome=="failure_message"))
                if pass and shown<10 then
                    shown=shown+1
                    local ci=c.callIndex
                    rows[#rows+1]={text=clipText(("%s#%s t=%s (%s) → %s%s%s"):format(UIX.obsCall==ci and "▼ " or "▶ ",tostring(ci),tostring(c.clock),clipText(c.args,24),tostring(c.outcome),#c.diff>0 and ("  ["..table.concat(c.diff,"; ").."]") or "",c.failure and ("  lỗi: "..c.failure) or ""),104),
                        color=c.failure and PALETTE.red or (c.confounded and PALETTE.amber or PALETTE.text),
                        click=function() if UIX.obsCall==ci then UIX.obsCall=nil else UIX.obsCall=ci end;pcall(UIX.render.obs) end}
                end
            end
            if shown==0 then rows[#rows+1]={text="Không có lần gọi nào khớp bộ lọc.",color=PALETTE.muted} end
            card("REMOTE INSPECTOR: "..clipText(seg(UIX.obsRemote),28).." (nhấn lần gọi để xem đầy đủ)",rows)
            local sel
            for _,c in ipairs(ins.history) do if UIX.obsCall and c.callIndex==UIX.obsCall then sel=c end end
            if sel then
                rows={
                    {text=clipText("Tham số: "..tostring(sel.args),104)},
                    {text=clipText("Kết quả trả về: "..tostring(sel.ret or "(không ghi)"),104)},
                    {text=("Kết quả quan sát: %s · trễ %s · cửa sổ %s%s%s"):format(tostring(sel.outcome),sel.latency and (sel.latency.."s") or "—",sel.window and (sel.window.."s") or "—",sel.stillChanging and " · còn đổi" or "",sel.confounded and " · chồng lần gọi" or ""),color=sel.confounded and PALETTE.amber or PALETTE.text}}
                for i,d in ipairs(sel.diff or {}) do if i<=4 then rows[#rows+1]={text=clipText("State: "..d,104),color=PALETTE.muted} end end
                if sel.failure then rows[#rows+1]={text=clipText("Thông báo lỗi: "..sel.failure,104),color=PALETTE.red} end
                card("LẦN GỌI #"..tostring(sel.callIndex),rows)
            end
        elseif det then
            rows={{text=("%d lần gọi quan sát được, hiển thị %d lần gần nhất"):format(det.total,det.shown),color=PALETTE.muted}}
            for _,c in ipairs(det.calls) do
                rows[#rows+1]={text=clipText(("t=%ss  (%s)  %s  trễ %s  cửa sổ %s%s%s%s"):format(tostring(c.clock),clipText(c.args,22),tostring(c.outcome),c.latency and (c.latency.."s") or "—",c.window and (c.window.."s") or "—",c.stillChanging and " còn đổi" or "",c.confounded and " · chồng lần gọi" or "",
                    (#c.diff>0 and ("  ["..table.concat(c.diff,"; ").."]") or "")..(c.failure and ("  lỗi: "..c.failure) or "")),104),
                    color=c.failure and PALETTE.red or (c.confounded and PALETTE.amber or PALETTE.text)}
            end
            card("CHI TIẾT: "..clipText(seg(UIX.obsRemote),30),rows)
        end

        rows={}
        local tl=it.timeline
        if tl and tl.events>0 then
            rows[#rows+1]={text=("%d sự kiện trong %ss"):format(tl.events,tostring(tl.durationSeconds)),color=PALETTE.muted}
            for i,e in ipairs(tl.firstEvents or {}) do
                if i>8 then break end
                rows[#rows+1]={text=("t=%ss  %s → %s%s"):format(tostring(e.clock),clipText(seg(e.remote),20),tostring(e.outcome),#(e.keys or {})>0 and ("  ["..table.concat(e.keys,",").."]") or "")}
            end
            for i,s in ipairs(tl.frequentSequences or {}) do if i<=3 then rows[#rows+1]={text=("Chuỗi lặp: %s ×%d (p=%s)"):format(s.sequence,s.count,tostring(s.probability)),color=PALETTE.green} end end
            for i,k in ipairs(tl.keySeries or {}) do if i<=3 then rows[#rows+1]={text=("Khóa %s: %s, %d lần đổi, nhảy tối đa %s"):format(clipText(k.key,18),k.shape,k.changes,tostring(k.maxJump)),color=PALETTE.muted} end end
        else rows[1]={text="Chưa có sự kiện quan sát.",color=PALETTE.muted} end
        card("DÒNG THỜI GIAN SỰ KIỆN",rows)

        rows={}
        for _,sr in ipairs(it.stateSeries and it.stateSeries.items or {}) do
            rows[#rows+1]={text=("%s  %s→%s (%d lần đổi)"):format(clipText(sr.key,20),tostring(sr.first),tostring(sr.last),sr.changes),spark=sr.spark}
        end
        if #rows==0 then rows[1]={text="Chưa có khóa số nào đổi đủ 3 lần.",color=PALETTE.muted} end
        card("BIẾN ĐỘNG TRẠNG THÁI THEO THỜI GIAN (sparkline)",rows)

        rows={}
        local pd=it.periodic
        if pd then
            rows[#rows+1]={text=("Thời gian quan sát %ss · chu kỳ dài nhất phát hiện được ≈ %ss"):format(tostring(pd.observedSeconds),tostring(pd.observableMaxPeriod or "—")),color=PALETTE.muted}
            for i,x in ipairs(pd.periodicKeys or {}) do if i<=4 then rows[#rows+1]={text=("Khóa %s đổi mỗi %ss (%d lần, %d%% không do lần gọi nào)"):format(clipText(x.key,20),tostring(x.periodSeconds),x.events,math.floor(x.unattributedShare*100)),color=PALETTE.green} end end
            for i,x in ipairs(pd.timeGated or {}) do if i<=3 then rows[#rows+1]={text=clipText(("%s %s (khóa %s)"):format(seg(x.remote),x.pattern,tostring(x.key)),100),color=PALETTE.amber} end end
            for i,x in ipairs(pd.hitRateShift or {}) do if i<=2 then rows[#rows+1]={text=("%s: tỷ lệ thành công %s → %s theo thời gian chạy"):format(seg(x.remote),tostring(x.firstHalf),tostring(x.secondHalf)),color=PALETTE.amber} end end
            if #rows==1 then rows[#rows+1]={text="Chưa thấy hành vi theo chu kỳ (cần ≥5 chu kỳ trong thời gian quan sát).",color=PALETTE.muted} end
        else rows[1]={text="Chưa có dữ liệu chu kỳ.",color=PALETTE.muted} end
        card("HÀNH VI THEO CHU KỲ / THỜI GIAN (giả thuyết)",rows)

        rows={}
        local cv=it.coverage
        if cv then
            rows[#rows+1]={text=("Độ phủ: %s%% (%s) · %d đối tượng · %d/%d lần gọi quan sát được · %d khóa state"):format(cv.completeness and tostring(math.floor(cv.completeness*100)) or "?",cv.level,cv.objects.total,cv.events.observed,cv.events.total,cv.state.keys),
                color=cv.level=="HIGH" and PALETTE.green or (cv.level=="LOW" and PALETTE.red or PALETTE.amber)}
            for i,g in ipairs(cv.gaps or {}) do if i<=5 then rows[#rows+1]={text=clipText("Thiếu: "..g.detail,104),color=PALETTE.amber} end end
            if #(cv.gaps or {})==0 then rows[#rows+1]={text="Không thấy khoảng trống đáng kể trong phần client quan sát được.",color=PALETTE.muted} end
        else rows[1]={text="Chưa có dữ liệu độ phủ.",color=PALETTE.muted} end
        card("COVERAGE — ĐÃ QUAN SÁT ĐƯỢC BAO NHIÊU, CÒN THIẾU GÌ",rows)

        rows={}
        local cv=it.capture
        if cv and cv.status=="OBSERVED_CAPTURE" then
            local fl=cv.flow or {}
            rows[#rows+1]={text=("Độ tin cậy thu thập: %s · %s · hook %s"):format(cv.level,cv.lossless and "KHÔNG MẤT DỮ LIỆU (đã ghi đĩa)" or "CÓ THỂ MẤT DỮ LIỆU",cv.hookVerified==true and "đã xác minh chạy" or (cv.hookVerified==false and "CHƯA thấy chạy" or "chưa kiểm")),
                color=cv.level=="HIGH" and PALETTE.green or (cv.level=="LOW" and PALETTE.red or PALETTE.amber)}
            rows[#rows+1]={text=("Luồng: hook thấy %s → ghi RAM %s → ghi đĩa %s (chờ %s) → phân tích %s → đo được kết quả %s"):format(tostring(fl.hookSeen),tostring(fl.recorded),tostring(fl.writtenToDisk or 0),tostring(fl.pendingOnDisk or 0),tostring(fl.callsAnalyzed),tostring(fl.callsObserved)),color=PALETTE.muted}
            if cv.disk and cv.disk.file then rows[#rows+1]={text=clipText("Tệp dữ liệu gốc: "..tostring(cv.disk.file),104),color=PALETTE.muted} end
            for i,r in ipairs(cv.reasons or {}) do if i<=5 then rows[#rows+1]={text=clipText(("Bỏ qua/mất %d × %s — %s"):format(r.count,r.code,r.detail),104),color=PALETTE.muted} end end
            for i,x in ipairs(cv.issues or {}) do if i<=3 then rows[#rows+1]={text=clipText(("[%s] %s → %s"):format(x.severity,x.detail,x.action),104),color=x.severity=="high" and PALETTE.red or PALETTE.amber} end end
        else rows[1]={text="Chưa có báo cáo thu thập (cần SCAN/REC để hook chạy).",color=PALETTE.muted} end
        card("CAPTURE RELIABILITY & COVERAGE — SỰ KIỆN GHI / BỎ QUA / NGUYÊN NHÂN",rows)

        rows={}
        local cpt=cv and cv.compat
        if cpt then
            rows[#rows+1]={text=("Executor: %s %s · mức hỗ trợ %s%s"):format(tostring(cpt.executor or "không rõ"),tostring(cpt.version or ""),cpt.grade,#(cpt.missing or {})>0 and (" · thiếu: "..table.concat(cpt.missing,", ")) or ""),
                color=cpt.grade=="FULL" and PALETTE.green or (cpt.grade=="LIMITED" and PALETTE.red or PALETTE.amber)}
            for _,f in ipairs(cpt.features or {}) do
                rows[#rows+1]={text=clipText(("%s %s — %s"):format(f.status=="supported" and "✓" or (f.status=="unsupported" and "✗" or "◐"),f.id,f.detail),104),color=f.status=="supported" and PALETTE.text or (f.status=="unsupported" and PALETTE.red or PALETTE.amber)}
            end
        else rows[1]={text="Chưa có thông tin tương thích executor.",color=PALETTE.muted} end
        card("EXECUTOR COMPATIBILITY — HỖ TRỢ TỪNG TÍNH NĂNG",rows)

        rows={}
        local sch=it.argSchema
        local selR=UIX.obsRemote
        local sd=sch and (selR and sch[selR] or nil)
        if sd then
            rows[#rows+1]={text=("%s: %d lần gọi · %d có tham số · %d có kết quả trả về · %s"):format(seg(selR),sd.calls,sd.withArgs,sd.withReturn,table.concat(sd.argCounts or {},", ")),color=PALETTE.muted}
            for i,p in ipairs(sd.args or {}) do
                if i<=10 then rows[#rows+1]={text=clipText(("%s: %s · có mặt %d%%%s%s%s%s%s"):format(p.path,p.types,math.floor(p.presence*100),p.optional and " (tùy chọn)" or "",p.min and (" · "..tostring(p.min).."…"..tostring(p.max)) or "",p.lenMax and (" · dài≤"..p.lenMax) or "",p.arrayMax and (" · mảng≤"..p.arrayMax) or "",p.truncated and " · BỊ CẮT" or ""),104),color=p.mixed and PALETTE.amber or PALETTE.text} end
            end
            for i,p in ipairs(sd.returns or {}) do if i<=3 then rows[#rows+1]={text=clipText(("trả về %s: %s"):format(p.path,p.types),104),color=PALETTE.muted} end end
            card("DEEP ARGUMENT INSPECTOR: "..clipText(seg(selR),26),rows)
        else
            local names={}
            for n in pairs(sch or {}) do names[#names+1]=n end
            table.sort(names,function(x,y) if sch[x].calls~=sch[y].calls then return sch[x].calls>sch[y].calls end return x<y end)
            for i,n in ipairs(names) do
                if i<=6 then
                    local mixed=0
                    for _,p in ipairs(sch[n].args or {}) do if p.mixed then mixed=mixed+1 end end
                    rows[#rows+1]={text=clipText(("%s: %d lần gọi · %d trường tham số%s (nhấn remote ở trên để xem chi tiết)"):format(seg(n),sch[n].calls,#(sch[n].args or {}),mixed>0 and (" · "..mixed.." lẫn kiểu") or ""),104)}
                end
            end
            if #rows==0 then rows[1]={text="Chưa có tham số đã mã hóa để soi.",color=PALETTE.muted} end
            card("DEEP ARGUMENT INSPECTOR — CẤU TRÚC THAM SỐ & KẾT QUẢ",rows)
        end

        rows={}
        local tl=it.remoteTimeline
        if tl and tl.total>0 then
            rows[#rows+1]={text=("%d lần gọi · %d có đổi state · %d có kết quả gameplay · %d đổi state mồ côi"):format(tl.calls,tl.withStateChange,tl.withGameplayResult,tl.orphanStateEvents),color=PALETTE.muted}
            local es=tl.entries or {}
            for i=#es,math.max(1,#es-11),-1 do
                local e=es[i]
                if e.k=="call" then
                    rows[#rows+1]={text=clipText(("t=%s %s(%s)%s → %s%s%s"):format(tostring(e.t),seg(e.remote),e.args,e.system and (" ["..e.system.."]") or "",tostring(e.outcome),#e.state>0 and ("  state: "..table.concat(e.state,"; ")) or "",#e.results>0 and ("  ⇒ "..e.results[1].kind..": "..e.results[1].text) or ""),104),
                        color=#e.results>0 and e.results[1].kind=="failure" and PALETTE.red or PALETTE.text}
                else
                    rows[#rows+1]={text=clipText(("t=%s state %s: %s → %s (không thuộc lần gọi nào)"):format(tostring(e.t),tostring(e.key),tostring(e.from),tostring(e.to)),104),color=PALETTE.amber}
                end
            end
        else rows[1]={text="Chưa có lần gọi quan sát được để dựng dòng thời gian.",color=PALETTE.muted} end
        card("REMOTE TIMELINE — REMOTE → STATE → KẾT QUẢ GAMEPLAY",rows)

        rows={}
        local lg=it.remoteLog
        if lg and lg.status=="OBSERVED_LOG" then
            local cp=lg.completeness or {}
            rows[#rows+1]={text=("%d lần gọi · có tham số %s%% · kết quả trả về %s%% · quan sát đầy đủ %s%% · gắn thao tác UI %s%% · biết nơi gọi %s%%"):format(lg.total,tostring(math.floor((cp.args or 0)*100)),tostring(math.floor((cp.ret or 0)*100)),tostring(math.floor((cp.observed or 0)*100)),tostring(math.floor((cp.trigger or 0)*100)),tostring(math.floor((cp.caller or 0)*100))),color=PALETTE.muted}
            for i,n in ipairs(lg.notes or {}) do if i<=2 then rows[#rows+1]={text=clipText(n,104),color=PALETTE.amber} end end
            for i,d in ipairs(lg.paramDrift or {}) do if i<=2 then rows[#rows+1]={text=clipText(("Lệch kiểu tham số: %s #%d: %s"):format(seg(d.remote),d.pos,d.types),104),color=PALETTE.amber} end end
            for i,g in ipairs(lg.captureGaps or {}) do if i<=1 then rows[#rows+1]={text=("Khoảng trống ghi nhận: %ss sau t=%s"):format(tostring(g.seconds),tostring(g.afterClock)),color=PALETTE.muted} end end
            local ev=lg.events or {}
            for i=#ev,math.max(1,#ev-7),-1 do
                local e=ev[i]
                rows[#rows+1]={text=clipText(("#%s t=%s %s(%s)%s → %s%s%s"):format(tostring(e.callIndex),tostring(e.clock),seg(e.remote),e.args,e.ret and (" ⇒ "..e.ret) or "",tostring(e.outcome or "chưa quan sát"),e.trigger and ("  ⟵ "..e.trigger) or "",e.caller and ("  @"..e.caller) or ""),104),
                    color=e.observed and PALETTE.text or PALETTE.muted}
            end
        else rows[1]={text="Chưa có nhật ký remote. SCAN rồi REC trong môi trường được phép kiểm thử.",color=PALETTE.muted} end
        card("REMOTE PRO — NHẬT KÝ SỰ KIỆN (tham số · thời điểm · kết quả · tác nhân)",rows)

        rows={}
        local at=it.attribution
        if at and at.status=="OBSERVED_ATTRIBUTION" then
            rows[#rows+1]={text=("%d sự kiện state: %d%% độc quyền một remote · %d mơ hồ · %d ngoài mọi cửa sổ gọi"):format(at.events,math.floor(at.exclusiveShare*100),at.ambiguous,at.unattributed),color=PALETTE.muted}
            for i,e in ipairs(at.edges or {}) do
                if i<=7 then
                    rows[#rows+1]={text=clipText(("%s → %s · độc quyền %d (diff khớp %d) · mơ hồ %d · trễ %s · %s · %s"):format(seg(e.remote),e.key,e.exclusive,e.confirmed,e.ambiguous,e.lag and (e.lag.median.."s") or "?",e.delta and (e.delta.direction..(e.delta.constant and (" cố định "..tostring(e.delta.mean)) or "")) or "?",e.strength),104),
                        color=e.strength=="strong" and PALETTE.green or (e.strength=="weak" and PALETTE.amber or PALETTE.text)}
                end
            end
            for i,u2 in ipairs(at.unattributedKeys or {}) do if i<=2 then rows[#rows+1]={text=("Khóa %s: %d/%d lần đổi không thuộc lần gọi nào"):format(u2.key,u2.events,u2.of),color=PALETTE.amber} end end
        else rows[1]={text="Chưa đủ sự kiện state và lần gọi để quy cho từng thay đổi.",color=PALETTE.muted} end
        card("REMOTE → STATE — QUY TỪNG SỰ KIỆN THAY ĐỔI CHO REMOTE",rows)

        rows={}
        local sq=it.sequences
        if sq and sq.status=="OBSERVED_SEQUENCES" then
            for i,f in ipairs(sq.frequent or {}) do if i<=4 then rows[#rows+1]={text=clipText(("Chuỗi: %s ×%d · xác suất %s · nhịp %s%s"):format(f.sequence,f.count,tostring(f.probability),f.gapMedian and (f.gapMedian.."s") or "?",f.regular and " đều" or ""),104)} end end
            for i,p in ipairs(sq.preconditions or {}) do if i<=3 then rows[#rows+1]={text=clipText("Tiền quyết: "..p.pattern,104),color=PALETTE.amber} end end
            for i,o in ipairs(sq.orderings or {}) do if i<=2 then rows[#rows+1]={text=clipText("Thứ tự: "..o.pattern,104),color=PALETTE.muted} end end
            for i,t in ipairs(sq.triggers or {}) do if i<=2 then rows[#rows+1]={text=clipText(("Kích hoạt: %s ← %s (%d/%d lần%s)"):format(seg(t.remote),t.trigger,t.count,t.of,t.ageMedian and (", cách "..t.ageMedian.."s") or ""),104),color=PALETTE.muted} end end
            if #rows==0 then rows[1]={text="Chưa thấy chuỗi lặp ≥3 lần hay tiền quyết rõ ràng.",color=PALETTE.muted} end
        else rows[1]={text="Cần ít nhất 6 lần gọi để phân tích chuỗi.",color=PALETTE.muted} end
        card("SEQUENCE ANALYZER — CHUỖI, THỨ TỰ, ĐIỀU KIỆN KÍCH HOẠT",rows)

        rows={}
        local bh=it.behavior
        local function vmark(v) return v=="reproduced" and "✓ tái lập" or (v=="partial" and "◐ một nửa" or (v=="not_reproduced" and "✗ không tái lập" or (v=="undetermined" and "? chưa đủ dữ liệu" or "chưa kiểm"))) end
        if bh and #(bh.rules or {})>0 then
            for i,r in ipairs(bh.rules) do
                if i<=8 then
                    rows[#rows+1]={text=clipText(("%s [%s] %s · chính xác %s (nền %s) n=%d%s · %s"):format(seg(r.remote),r.kind,r.cond,tostring(r.accuracy),tostring(r.baseline),r.n,r.p and (" p="..r.p) or "",vmark(r.validation)),104),
                        color=r.validation=="reproduced" and PALETTE.green or ((r.validation=="not_reproduced") and PALETTE.red or PALETTE.amber)}
                end
            end
        else rows[1]={text=("Chưa tìm thấy quy luật đủ rõ (cần ≥8 lần gọi/remote, cả thành công lẫn thất bại)."),color=PALETTE.muted} end
        card("BEHAVIOR INTELLIGENCE — COOLDOWN & ĐIỀU KIỆN THÀNH CÔNG (giả thuyết)",rows)

        rows={}
        local vl=it.validation
        if vl and vl.status=="OBSERVED_VALIDATION" then
            rows[#rows+1]={text=("Kiểm chứng chia đôi thời gian: %s · %d/%d quy tắc tái lập · %d không tái lập · nửa đầu %d / nửa sau %d lần gọi"):format(vl.verdict,vl.reproduced,vl.rules,vl.notReproduced,vl.firstHalf,vl.secondHalf),
                color=vl.verdict=="VALIDATED" and PALETTE.green or (vl.verdict=="UNSTABLE" and PALETTE.red or PALETTE.amber)}
            local names={}
            for n in pairs(vl.analyzers or {}) do names[#names+1]=n end
            table.sort(names)
            for _,n in ipairs(names) do
                local a=vl.analyzers[n]
                rows[#rows+1]={text=("%s: %d quy tắc · tái lập %d · một nửa %d · không %d · chưa đủ %d"):format(n,a.rules,a.reproduced,a.partial,a.notReproduced,a.undetermined),color=PALETTE.muted}
            end
            for i,f in ipairs(vl.flagged or {}) do if i<=2 then rows[#rows+1]={text=clipText("Không tái lập (nghi suy luận sai): "..f.key,104),color=PALETTE.red} end end
        elseif vl and vl.status=="TOO_FEW" then rows[1]={text="Cần ≥20 lần gọi để chia dữ liệu và kiểm chứng.",color=PALETTE.muted}
        else rows[1]={text="Chưa có kết quả kiểm chứng.",color=PALETTE.muted} end
        local rp2=it.replay
        if rp2 and rp2.status then rows[#rows+1]={text=clipText("Phân tích lại cùng dữ liệu (hồi quy thuật toán): "..tostring(rp2.status),104),color=PALETTE.muted} end
        card("REPLAY & VALIDATION — TÁI LẬP TRÊN DỮ LIỆU ĐÃ GHI",rows)

        rows={}
        local eg=it.evidenceGraph
        local chains=eg and eg.chains or {}
        local lastG=RUM.Unify and RUM.Unify.lastGraph
        if lastG then
            local okC,c2=pcall(RUM.Intel.graphChains,lastG,12)
            if okC and type(c2)=="table" then chains=c2 end
        end
        if #chains>0 then
            rows[#rows+1]={text=("%d nút · %d cạnh · Remote → State → Gameplay → Bất thường / AI"):format(eg and eg.nodes or 0,eg and eg.edges or 0),color=PALETTE.muted}
            for i,c in ipairs(chains) do
                if i>8 then break end
                local ci=i
                rows[#rows+1]={text=clipText(("%s%s → %s → %s%s%s · %d/%s · %s"):format(UIX.obsChain==ci and "▼ " or "▶ ",c.remote,c.key,c.system,#(c.findings or {})>0 and (" → ⚑"..c.findings[1]) or "",c.ai and (" → AI "..c.ai) or "",c.hits,tostring(c.of or "?"),tostring(c.confidence)),104),
                    color=c.confidence=="strong" and PALETTE.green or (c.confidence=="weak" and PALETTE.amber or PALETTE.text),
                    click=function() if UIX.obsChain==ci then UIX.obsChain=nil else UIX.obsChain=ci end;pcall(UIX.render.obs) end}
            end
        else rows[1]={text="Chưa có chuỗi Remote → State nào đủ bằng chứng (cần REC các hành động có đổi state).",color=PALETTE.muted} end
        card("EVIDENCE GRAPH — REMOTE → STATE → GAMEPLAY → AI (nhấn chuỗi để xem bằng chứng)",rows)
        local sc=UIX.obsChain and chains[UIX.obsChain]
        if sc then
            local cl={}
            for i,x in ipairs(sc.calls or {}) do if i<=5 then cl[#cl+1]="#"..tostring(x) end end
            rows={
                {text=clipText(("Remote %s đổi khóa %s trong %d/%s lần gọi (%s%%) · độ tin cậy %s"):format(sc.remote,sc.key,sc.hits,tostring(sc.of or "?"),tostring(math.floor((sc.strength or 0)*100)),tostring(sc.confidence)),104)},
                {text=clipText("Call gốc: "..(#cl>0 and table.concat(cl,", ") or "không còn trong bộ nhớ"),104),color=PALETTE.muted},
                {text=clipText(("Khóa %s thuộc cơ chế %s"):format(sc.key,sc.system),104)}}
            if sc.causal then rows[#rows+1]={text=clipText("Đối chứng nền: "..tostring(sc.causal),104),color=PALETTE.muted} end
            if (sc.confounded or 0)>0 then rows[#rows+1]={text=("%d lần gọi chồng nhau có thể làm nhiễu"):format(sc.confounded),color=PALETTE.amber} end
            for i,f in ipairs(sc.findings or {}) do if i<=2 then rows[#rows+1]={text=clipText("Phát hiện liên quan: "..tostring(f),104),color=PALETTE.amber} end end
            if sc.ai then rows[#rows+1]={text=clipText("AI nêu về cơ chế này: "..tostring(sc.ai),104)} end
            rows[#rows+1]={text="Mở Remote Inspector cho remote này",color=PALETTE.green,click=function() UIX.obsRemote=tostring(sc.remoteId):gsub("^R:","");pcall(UIX.render.obs) end}
            rows[#rows+1]={text="Liên kết là tương quan quan sát phía client (HYPOTHESIS), không chứng minh logic server.",color=PALETTE.muted}
            card("BẰNG CHỨNG: "..clipText(sc.remote,16).." → "..clipText(sc.key,16),rows)
        end

        rows={}
        local tr=it.traces
        if tr and next(tr.mechanisms or {}) then
            local names={}
            for sys in pairs(tr.mechanisms) do names[#names+1]=sys end
            table.sort(names,function(x,y) local a,b=tr.mechanisms[x].callCount,tr.mechanisms[y].callCount if a~=b then return a>b end return x<y end)
            for i,sys in ipairs(names) do
                if i>6 then break end
                local t=tr.mechanisms[sys]
                local sysName=sys
                rows[#rows+1]={text=("%s%s · %d call (#%s…) · %d state seq · phiên %s%s"):format(UIX.obsTrace==sysName and "▼ " or "▶ ",clipText(sys,18),t.callCount,tostring(t.calls[1] or "-"),t.stateCount,tostring(tr.sessionId),#(tr.scans or {})>0 and (" · "..tr.scans[1]) or ""),
                    click=function() if UIX.obsTrace==sysName then UIX.obsTrace=nil else UIX.obsTrace=sysName end;pcall(UIX.render.obs) end}
            end
        else rows[1]={text="Chưa có kết luận nào có call/state gốc để truy vết.",color=PALETTE.muted} end
        card("TRUY VẾT BẰNG CHỨNG (nhấn để xem call và state gốc)",rows)
        local td=UIX.obsTrace and it.traceDetails and it.traceDetails[UIX.obsTrace]
        if td then
            rows={}
            for _,c in ipairs(td.calls) do rows[#rows+1]={text=clipText(("call #%s t=%s %s (%s) → %s%s"):format(tostring(c.callIndex),tostring(c.clock),seg(c.remote),clipText(c.args,20),tostring(c.outcome),#c.diff>0 and ("  ["..table.concat(c.diff,"; ").."]") or ""),104)} end
            for _,e in ipairs(td.state) do rows[#rows+1]={text=clipText(("state seq #%s t=%s %s: %s → %s"):format(tostring(e.seq),tostring(e.clock),tostring(e.key),tostring(e.from),tostring(e.to)),104),color=PALETTE.muted} end
            if #rows==0 then rows[1]={text="Không giải mã được (dữ liệu gốc đã bị cắt khỏi bộ nhớ).",color=PALETTE.muted} end
            card("DỮ LIỆU GỐC CỦA: "..clipText(UIX.obsTrace,26),rows)
        end

        rows={}
        local pr=it.protocol
        if pr and pr.status=="OBSERVED_DIFF" then
            rows[#rows+1]={text=("So với phiên %s: %d thay đổi · %d remote mới · %d không còn thấy%s"):format(tostring(pr.previousSession),pr.changeTotal,#pr.newRemotes,#pr.notObservedNow,pr.versionChanged and " · KHÁC PHIÊN BẢN" or ""),color=pr.changeTotal>0 and PALETTE.amber or PALETTE.text}
            for i,c in ipairs(pr.changes or {}) do if i<=5 then rows[#rows+1]={text=clipText(("%s.%s: %s → %s"):format(seg(c.remote),c.field,tostring(c.before),tostring(c.after)),104),color=PALETTE.muted} end end
        elseif pr and pr.status=="BASELINE" then rows[1]={text="Đã lưu chữ ký giao tiếp làm mốc; chưa có phiên trước để so.",color=PALETTE.muted}
        else rows[1]={text="Chưa có dữ liệu giao thức.",color=PALETTE.muted} end
        card("PROTOCOL EVOLUTION — THAY ĐỔI GIAO TIẾP GIỮA CÁC PHIÊN",rows)

        rows={}
        local ca=it.causal
        if ca and #(ca.results or {})>0 then
            rows[1]={text=("Đối chứng quan sát (cửa sổ %ss, kiểm định hoán vị) — chưa phải can thiệp"):format(tostring(ca.window)),color=PALETTE.muted}
            for i,x in ipairs(ca.results) do
                if i>6 then break end
                rows[#rows+1]={text=clipText(("%s → %s: %s · sau hành động %d%% / nền %s%% · p=%s%s"):format(seg(x.remote),clipText(x.key,14),x.verdict,math.floor(x.hitRate*100),x.controlRate and tostring(math.floor(x.controlRate*100)) or "?",tostring(x.permutationP),x.periodicKeyConfound and " · khóa chu kỳ" or ""),104),
                    color=x.verdict=="associated_beyond_background" and PALETTE.green or (x.verdict=="insufficient_controls" and PALETTE.muted or PALETTE.amber)}
            end
            if ca.interventionPlan then rows[#rows+1]={text=("Cần can thiệp trong Studio được cấp quyền cho %d cặp chưa kết luận được."):format(#ca.interventionPlan.pairs),color=PALETTE.amber} end
        else rows[1]={text="Chưa đủ lần gọi (≥6/remote) hoặc thời gian quan sát để đối chứng.",color=PALETTE.muted} end
        card("CAUSAL VALIDATION — SỰ KIỆN CÓ THỰC SỰ TẠO THAY ĐỔI?",rows)

        rows={}
        local rp=it.replay
        if rp then
            rows[#rows+1]={text=("Bộ dữ liệu %s · %d call · %d bộ phân tích: %s"):format(tostring(rp.dataset and rp.dataset.hash or "?"),rp.dataset and rp.dataset.calls or 0,rp.analyzers or 0,tostring(rp.status)),color=rp.status=="BEHAVIOR_CHANGED" and PALETTE.amber or PALETTE.text}
            for i,c in ipairs(rp.changes or {}) do if i<=4 then rows[#rows+1]={text=("%s: +%d / -%d%s"):format(c.analyzer,c.addedTotal,c.removedTotal,c.versionChanged and (" · "..tostring(c.versionBefore).."→"..tostring(c.versionAfter)) or ""),color=PALETTE.muted} end end
            if rp.note then rows[#rows+1]={text=clipText(rp.note,104),color=PALETTE.muted} end
        else rows[1]={text="Chưa có dữ liệu phân tích lại.",color=PALETTE.muted} end
        card("OFFLINE REPLAY & REGRESSION",rows)

        rows={}
        local ex=it.explorer
        local objsT=masterDb and masterDb.objects or nil
        if ex then rows[#rows+1]={text=("%d đối tượng · sâu tối đa %d · lớp nhiều nhất %s"):format(ex.objects,ex.maxDepth,ex.topClasses[1] and (ex.topClasses[1].class.."×"..ex.topClasses[1].count) or "?"),color=PALETTE.muted} end
        if objsT and next(objsT)~=nil then
            if UIX.exIdxIt~=it or not UIX.exIdx then UIX.exIdx=RUM.Intel.explorerIndex(objsT);UIX.exIdxIt=it end
            UIX.exOpen=UIX.exOpen or {}
            local budget=18
            local function walk(path,depth)
                local kids,total=RUM.Intel.exChildren(UIX.exIdx,objsT,path,14)
                for _,k in ipairs(kids) do
                    if budget<=0 then return end
                    budget=budget-1
                    local open=UIX.exOpen[k.path]
                    local kp=k.path
                    rows[#rows+1]={text=clipText(string.rep("   ",depth)..(k.children>0 and (open and "▼ " or "▶ ") or "• ")..k.name.."  "..tostring(k.class or "")..(k.children>0 and ("  ("..k.children..")") or "")..((k.changes or 0)>0 and ("  đổi "..k.changes.."×") or ""),100),
                        color=(UIX.exSel==kp) and PALETTE.green or ((k.changes or 0)>0 and PALETTE.amber or PALETTE.text),
                        click=function()
                            if k.children>0 then UIX.exOpen[kp]=not UIX.exOpen[kp] or nil end
                            if k.exists then UIX.exSel=kp end
                            pcall(UIX.render.obs)
                        end}
                    if open then walk(kp,depth+1) end
                end
                if total and total>#kids and budget>0 then budget=budget-1;rows[#rows+1]={text=string.rep("   ",depth).."… còn "..(total-#kids).." mục (dùng ô tìm kiếm)",color=PALETTE.muted} end
            end
            walk("",0)
            if UIX.exIdx.truncated then rows[#rows+1]={text="Chỉ lập chỉ mục 30000 đối tượng đầu tiên.",color=PALETTE.amber} end
        else rows[#rows+1]={text="Chưa có dữ liệu đối tượng.",color=PALETTE.muted} end
        card("EXPLORER PRO — CÂY TƯƠNG TÁC (nhấn ▶/▼ để mở, nhấn tên để xem thuộc tính)",rows)

        local q=tostring(UIX.obsQuery or "")
        if q~="" and not q:match("^%s*spy[%s:]") and not q:match("^%s*spy$") then
            local res,tot=RUM.Intel.searchPro(objsT or {},q,12)
            rows={}
            for _,r in ipairs(res) do
                local key=r.key
                rows[#rows+1]={text=clipText(("%s · %s%s%s"):format(key,tostring(r.class),(r.changes or 0)>0 and (" · đổi "..r.changes.."×") or "",r.match and (" · "..r.match) or ""),100),
                    click=function()
                        UIX.exSel=key
                        UIX.exOpen=UIX.exOpen or {}
                        local acc=""
                        for p in (key:gsub("#%d+$","")):gmatch("[^%.]+") do
                            acc=(acc=="") and p or (acc.."."..p)
                            UIX.exOpen[acc]=true
                        end
                        pcall(UIX.render.obs)
                    end}
            end
            if #rows==0 then rows[1]={text="Không có đối tượng khớp.",color=PALETTE.muted} end
            if (tot or 0)>#rows then rows[#rows+1]={text=("… tổng %d kết quả, hiển thị %d"):format(tot,#res),color=PALETTE.muted} end
            card("KẾT QUẢ TÌM KIẾM: "..clipText(q,30),rows)
        end

        local so=UIX.exSel and objsT and RUM.Intel.exObject(objsT,UIX.exSel,10)
        if so then
            rows={{text=clipText(("%s · %s · %s · xuất hiện %s · biến mất %s · đổi %d lần"):format(tostring(so.class),tostring(so.category),so.present==false and "đang vắng" or "hiện diện",tostring(so.appearances),tostring(so.disappearances),so.changes),104),color=PALETTE.muted}}
            for i,p in ipairs(so.properties) do if i<=12 then rows[#rows+1]={text=clipText(p.name.." = "..p.value,104)} end end
            if so.propertyTotal>12 then rows[#rows+1]={text=("… %d thuộc tính nữa"):format(so.propertyTotal-12),color=PALETTE.muted} end
            for i,a in ipairs(so.attributes) do if i<=4 then rows[#rows+1]={text=clipText("attribute "..a.name.." = "..a.value,104),color=PALETTE.muted} end end
            if #so.tags>0 then rows[#rows+1]={text=clipText("tag: "..table.concat(so.tags,", "),104),color=PALETTE.muted} end
            if #so.history==0 then rows[#rows+1]={text="Chưa ghi nhận thay đổi nào của đối tượng này.",color=PALETTE.muted}
            else
                rows[#rows+1]={text=("LỊCH SỬ THAY ĐỔI (%d lần, mới nhất trước)"):format(so.historyTotal),color=PALETTE.green}
                local shown=0
                for i=#so.history,1,-1 do
                    local h=so.history[i]
                    local f=h.fields[1]
                    if shown<6 then
                        shown=shown+1
                        rows[#rows+1]={text=clipText(("lần quét %s: %s %s → %s%s"):format(tostring(h.scan),f and f.field or "?",f and f.before or "?",f and f.after or "?",h.fieldCount>1 and (" (+"..(h.fieldCount-1).." trường)") or ""),104),color=PALETTE.amber}
                    end
                end
            end
            card("ĐỐI TƯỢNG: "..clipText(UIX.exSel,44),rows)
        end

        rows={}
        local rf=it.references
        if rf then
            local c=rf.counts or {}
            rows[#rows+1]={text=("ObjectValue %d (%d treo) · script→remote %d · require %d"):format(c.object_ref or 0,rf.danglingObjectRefs or 0,c.script_remote or 0,c.script_require or 0)}
            for i,h in ipairs(rf.hubs or {}) do if i<=4 then rows[#rows+1]={text=("Được tham chiếu nhiều: %s ×%d"):format(clipText(h.target,60),h.referencedBy),color=PALETTE.muted} end end
            if (rf.remotesWithoutSourceRefTotal or 0)>0 then rows[#rows+1]={text=("%d remote không thấy trong mã client: %s"):format(rf.remotesWithoutSourceRefTotal,clipText(table.concat(rf.remotesWithoutSourceRef,", "),60)),color=PALETTE.amber} end
        else rows[1]={text="Chưa có dữ liệu tham chiếu.",color=PALETTE.muted} end
        card("QUAN HỆ PHỤ THUỘC GIỮA ĐỐI TƯỢNG",rows)

        rows={}
        local ch=it.changes
        if ch and ch.status=="OBSERVED_DIFF" then
            rows[#rows+1]={text=("So với phiên %s: +%d · -%d · đổi %d · giữ nguyên %d%s"):format(tostring(ch.previousSession),ch.added,ch.removed,ch.changed,ch.unchanged,ch.versionChanged and " · KHÁC PHIÊN BẢN" or "")}
            for i,x in ipairs(ch.byProperty or {}) do if i<=4 then rows[#rows+1]={text=("Thuộc tính đổi: %s ×%d"):format(x.property,x.count),color=PALETTE.muted} end end
            for i,d in ipairs(ch.detail or {}) do
                if i>3 then break end
                local f=d.fields[1]
                rows[#rows+1]={text=clipText(("%s: %s %s → %s"):format(d.key,f.field,f.before,f.after),96),color=PALETTE.muted}
            end
        elseif ch and ch.status=="BASELINE" then rows[1]={text="Đã lưu mốc phiên này; chưa có phiên trước để so.",color=PALETTE.muted}
        else rows[1]={text="Chưa có dữ liệu thay đổi.",color=PALETTE.muted} end
        card("THEO DÕI THAY ĐỔI GIỮA CÁC PHIÊN",rows)
    end
end

-- ======================= V10.2 UI: PHAN TICH SAU + SUC KHOE + TAI NGUYEN =======================
do
    local function clipText(s,n) s=tostring(s or "");if #s>n then return s:sub(1,n-1).."…" end;return s end
    local function seg(p) p=tostring(p or "");return p:match("([^%.]+)$") or p end
    local function gradeColor(g) return g=="A" and PALETTE.green or (g=="B" and PALETTE.amber or PALETTE.muted) end

    UIX.render.deep=function()
        if closed or UIX.mode~="deep" then return end
        local card=newCards(deepFrame,"DeepCard",0)
        local d=V9.last and V9.last.deep
        if not d then
            card("PHÂN TÍCH SÂU",{
                {text="Chưa có kết quả. SCAN tự phân tích; sau REC tự phân tích lại. Kết quả sâu xuất hiện ở đây.",color=PALETTE.amber},
                {text="Mọi kết luận là TƯƠNG QUAN quan sát phía client, không chứng minh logic server.",color=PALETTE.muted},
            })
            return
        end
        local u=V9.last and V9.last.unified
        if u and u.summary then
            local c=u.summary.counts
            local ur={{text=("%d cơ chế: ĐỦ BẰNG CHỨNG %d · MỘT PHẦN %d · THIẾU %d · tham chiếu kiểm chứng %d/%d"):format(u.basis.mechanisms,c.SUPPORTED,c.PARTIAL,c.INSUFFICIENT,u.basis.refsVerified,u.basis.refsChecked),color=PALETTE.muted}}
            local tag={SUPPORTED="ĐỦ",PARTIAL="MỘT PHẦN",INSUFFICIENT="THIẾU"}
            for i,m in ipairs(u.mechanisms) do
                if i>12 then break end
                ur[#ur+1]={text=("[%s] %s · giai đoạn %d%%%s · khoảng trống %d"):format(tag[m.verdict] or m.verdict,clipText(m.system,22),math.floor(m.completeness*100),m.confidence and (" · tin cậy "..m.confidence.grade) or "",#m.gaps),
                    color=m.verdict=="SUPPORTED" and PALETTE.green or (m.verdict=="PARTIAL" and PALETTE.amber or PALETTE.muted)}
            end
            local tg={}
            for i,g in ipairs(u.summary.topGaps) do if i<=4 then tg[#tg+1]=g.code.."×"..g.mechanisms end end
            ur[#ur+1]={text="Khoảng trống phổ biến: "..(#tg>0 and table.concat(tg,", ") or "không có"),color=PALETTE.muted}
            if #u.summary.unassignedRemotes>0 then ur[#ur+1]={text="Remote chưa gán cơ chế: "..clipText(table.concat(u.summary.unassignedRemotes,", "),90),color=PALETTE.amber} end
            card("BÁO CÁO THỐNG NHẤT THEO CƠ CHẾ (7 lớp + 12 hệ thống + phân tích sâu)",ur)
        end
        local b=d.basis
        local rows={{text=("Cơ sở: %d lần gọi (hợp lệ %d) · %d lần quét · %d phiên trong sổ tri thức · %d tương quan"):format(b.calls,b.validCalls,b.scans,b.sessionsInLedger,d.totalCorrelations or 0),color=PALETTE.muted}}
        for i,c in ipairs(d.correlations) do
            if i>9 then break end
            rows[#rows+1]={text=("[%s %d] %s %s → %s · %d/%d lần%s%s%s"):format(c.confidence.grade,c.confidence.score,seg(c.remote),clipText(c.args,26),clipText(c.key,24),c.hits,c.calls,
                c.meanDelta and (" · Δ"..tostring(c.meanDelta)) or "",c.ambient and " · NỀN" or "",c.contradicted and " · MÂU THUẪN" or ""),
                color=c.ambient and PALETTE.muted or gradeColor(c.confidence.grade)}
        end
        card("ĐỘ TIN CẬY BẰNG CHỨNG (A ≥75 · B ≥50 · C <50)",rows)

        rows={}
        for i,c in ipairs(d.contradictions) do
            if i>6 then break end
            local hc=c.hiddenCondition and c.hiddenCondition.candidates[1]
            rows[#rows+1]={text=("%s → %s: có %d / không %d%s"):format(seg(c.remote),clipText(c.key,22),c.hits,c.misses,hc and ("  ⇒ giả thuyết: "..hc.rule) or "  (chưa tách được điều kiện)"),color=PALETTE.amber}
        end
        if #rows==0 then rows[1]={text="Không phát hiện mâu thuẫn trong dữ liệu hiện có.",color=PALETTE.muted} end
        rows[#rows+1]={text=("Khóa 'nền' đã loại khỏi kết luận: %s"):format(#d.ambientKeys>0 and clipText(table.concat(d.ambientKeys,", "),90) or "không có"),color=PALETTE.muted}
        card("ĐIỀU KIỆN ẨN · MÂU THUẪN · NỀN",rows)

        local sd=d.scanDiff
        rows={{text=("%d đối tượng đổi thuộc tính giữa các lần quét · bỏ qua %d thay đổi nhiễu (vị trí/vận tốc...)"):format(sd.changedObjects,sd.volatileChangesIgnored),color=PALETTE.muted}}
        for i,a in ipairs(sd.aggregates) do
            if i>6 then break end
            local s=a.samples[1]
            rows[#rows+1]={text=("%s.%s ×%d%s"):format(a.class,a.field,a.objects,s and ("  ("..clipText(s.before,16).." → "..clipText(s.after,16)..")") or "")}
        end
        for i,x in ipairs(sd.callsByScan) do
            if i>3 then break end
            local t={}
            for j,r in ipairs(x.topRemotes) do if j<=3 then t[#t+1]=r.remote.."×"..r.calls end end
            rows[#rows+1]={text=("Quét %s: %d lần gọi · %s"):format(clipText(x.scanId,18),x.validCalls,table.concat(t,", ")),color=PALETTE.muted}
        end
        card("THAY ĐỔI GIỮA CÁC LẦN QUÉT (TƯƠNG QUAN THỜI GIAN)",rows)

        if #sd.unlockHints>0 then
            rows={}
            for i,u in ipairs(sd.unlockHints) do
                if i>6 then break end
                rows[#rows+1]={text=("%s %s=false→true  ·  %s"):format(u.className,u.field,clipText(u.path,60)),color=PALETTE.amber}
            end
            card("KHÓA MỞ GIAO DIỆN (GIẢ THUYẾT)",rows)
        end

        local cv=d.coverage
        rows={{text=("Remote đã gọi %d/%d (%s%%)"):format(cv.remotesCalled,cv.remotesInventory,tostring(cv.percent or "?")),color=(cv.percent or 0)>=60 and PALETTE.green or PALETTE.amber}}
        for i,r in ipairs(cv.requests) do
            if i>6 then break end
            rows[#rows+1]={text=clipText(r.instruction,110),color=PALETTE.amber}
        end
        card("ĐỘ PHỦ RECORD · YÊU CẦU PLAYTEST CỤ THỂ",rows)

        rows={}
        local names={}
        for r,sh in pairs(d.argShapes) do names[#names+1]={r=r,sh=sh} end
        table.sort(names,function(a,b) if a.sh.calls~=b.sh.calls then return a.sh.calls>b.sh.calls end return a.r<b.r end)
        for i,x in ipairs(names) do
            if i>7 then break end
            local ps={}
            for pi=1,math.min(x.sh.argcMax,4) do
                local p=x.sh.positions[pi]
                if p then
                    local ty={}
                    for t in pairs(p.types) do ty[#ty+1]=t end
                    table.sort(ty)
                    ps[#ps+1]=pi..":"..table.concat(ty,"/")..((p.min and p.max) and ("["..tostring(p.min)..".."..tostring(p.max).."]") or "")
                end
            end
            rows[#rows+1]={text=("%s ×%d · %d-%d tham số · %s"):format(seg(x.r),x.sh.calls,x.sh.argcMin,x.sh.argcMax,table.concat(ps," "))}
        end
        if #rows==0 then rows[1]={text="Chưa có lần gọi Remote nào mang tham số.",color=PALETTE.muted} end
        card("HÌNH DẠNG THAM SỐ REMOTE (dùng đối chiếu mã AI viết)",rows)

        local rg,cs=d.regression,d.crossSession
        rows={{text=("Sổ tri thức: %d phiên · phiên bản game: %s"):format(cs.sessions,table.concat(cs.placeVersions,", ")),color=PALETTE.muted},
            {text=("Cặp tăng độ tin cậy nhờ nhiều phiên: %d"):format(#cs.strengthened),color=PALETTE.muted}}
        if rg.against then
            rows[#rows+1]={text=("So với phiên trước (%s): mất %d Remote · mới %d · đổi chữ ký %d · mất %d khóa state"):format(rg.sameVersion and "cùng bản" or "KHÁC bản game",#rg.missingRemotes,#rg.newRemotes,#rg.shapeChanges,#rg.vanishedKeys),color=(not rg.sameVersion and (#rg.missingRemotes+#rg.shapeChanges>0)) and PALETTE.amber or PALETTE.text}
            rows[#rows+1]={text=clipText(rg.note,120),color=PALETTE.muted}
        else
            rows[#rows+1]={text=rg.note or "Chưa có phiên trước để so sánh.",color=PALETTE.muted}
        end
        card("LIÊN PHIÊN · HỒI QUY GIỮA PHIÊN BẢN GAME",rows)
    end
    task.spawn(function()
        while not closed do
            if UIX.mode=="deep" then pcall(UIX.render.deep) end
            task.wait(4)
        end
    end)

    -- ---- System: suc khoe, tai nguyen, token ----
    local baseSys=UIX.render.sys
    local health={}
    local function runHealth()
        local rows={}
        local S,T,K=RUM.Storage,RUM.State,RUM.Config
        local function add(name,status,note) rows[#rows+1]={name=name,status=status,note=note or ""} end
        local caps=S.caps()
        add("File API",(caps.write and caps.read and caps.exists) and "OK" or "CẦN CHÚ Ý",("ghi %s · đọc %s · kiểm tra %s"):format(tostring(caps.write),tostring(caps.read),tostring(caps.exists)))
        if S.available() then
            local d=S.readJson(T.file(),16*1024*1024)
            if d then add("State","OK","đọc lại được, lưu lúc "..tostring(d.savedAt))
            elseif S.exists(T.file()) then add("State","CẦN CHÚ Ý","file có nhưng không đọc/giải mã được (thử bản .tmp)")
            else add("State","CHƯA CÓ","chưa lưu lần nào") end
        else add("State","KHÔNG KIỂM TRA ĐƯỢC","executor thiếu file API") end
        local sh=K.ns.ai.share
        add("Cấu hình AI",(math.abs(sh.analyst+sh.developer+sh.reviewer-1)<1e-6) and "OK" or "CẦN CHÚ Ý",("share %.0f/%.0f/%.0f · mode %s"):format(sh.analyst*100,sh.developer*100,sh.reviewer*100,K.ns.ai.mode))
        add("API key",V10 and V10.anyKey() and "OK" or "CẦN CHÚ Ý",V10 and V10.anyKey() and "có ít nhất 1 key" or "chưa có key: chạy handoff hoặc thêm key")
        local okA=V10 and V10.authorized()
        add("Quyền dự án (Function Factory)",okA and "OK" or "CẦN CHÚ Ý",okA and "đã cấp" or "chưa cấp: viết source bị khoá")
        add("Lỗi ghi file",S.stats.failures==0 and "OK" or "CẦN CHÚ Ý",S.stats.failures==0 and "không có" or tostring(S.stats.lastError))
        add("Handler sự kiện",RUM.Bus.lastError and "CẦN CHÚ Ý" or "OK",tostring(RUM.Bus.lastError or "không lỗi"))
        local okD,errD=pcall(V9.dbConsistency,masterDb)
        add("Master DB",okD and "OK" or "CẦN CHÚ Ý",okD and "kiểm tra nhất quán chạy được" or clipText(tostring(errD),80))
        local tr=RUM.Tests.last
        add("Tự kiểm tra",tr and (tr.fail==0 and "OK" or "CẦN CHÚ Ý") or "CHƯA CHẠY",tr and ("PASS %d · FAIL %d · SKIP %d"):format(tr.pass,tr.fail,tr.skip) or "chưa bấm chạy")
        health={rows=rows,at=RUM.Util.utc()}
    end
    UIX.render.sys=function()
        baseSys()
        if closed or UIX.mode~="sys" then return end
        local card=newCards(sysFrame,"SysHealth",50)
        local rows={}
        if health.rows then
            for _,r in ipairs(health.rows) do
                rows[#rows+1]={text=("[%s] %s — %s"):format(r.status,r.name,clipText(r.note,80)),color=r.status=="OK" and PALETTE.green or (r.status=="CẦN CHÚ Ý" and PALETTE.amber or PALETTE.muted)}
            end
            rows[#rows+1]={text="Kiểm tra lúc "..health.at.." — chỉ phản ánh thời điểm bấm.",color=PALETTE.muted}
        else
            rows[1]={text="Chưa chạy. Bấm KIỂM TRA để rà file API, State, cấu hình, key, quyền, Master DB.",color=PALETTE.muted}
        end
        rows[#rows+1]={text="Chạy kiểm tra sức khỏe",btns={{label="KIỂM TRA",w=70,color=PALETTE.greenDark,fn=function() runHealth() end}}}
        card("SỨC KHỎE HỆ THỐNG",rows)
        local M=RUM.Metrics
        local mem=collectgarbage("count")/1024
        local lim=RUM.Config.ns.scanner.memSoftLimitMB
        card("TÀI NGUYÊN · TOKEN AI",{
            {text=("Bộ nhớ Lua %.0f MB / ngưỡng mềm %d MB (vượt ngưỡng: tự giải phóng lịch sử cũ nhất)"):format(mem,lim),color=mem>lim and PALETTE.amber or PALETTE.text},
            {text=("AI: %d lượt · ~%d token (%d lượt do API báo, còn lại ước tính byte/4) · %d byte"):format(M.ai,M.aiTokens,M.aiCallsReported,M.aiBytes),color=PALETTE.muted},
            {text=("RUM đã xử lý %d bản ghi phân tích · %d thao tác pipeline"):format(M.rumRecords,M.rum),color=PALETTE.muted},
        })
        local SCc=RUM.Scanner
        local names={}
        for _,id in ipairs(SCc.order) do names[#names+1]=(SCc.selection[id] and "☑" or "☐")..id end
        card("SCANNER CORE · MỘT PIPELINE (độc lập với AI)",{
            {text=("Giai đoạn: %s%s"):format(SCc.stage,SCc.stageAt and (" · "..SCc.stageAt) or ""),color=SCc.stage=="idle" and PALETTE.text or PALETTE.amber},
            {text="SCAN: thu thập → kiểm tra → cơ chế → Master DB → 12 hệ thống + phân tích sâu. REC xong tự phân tích lại.",color=PALETTE.muted},
            {text=("Đã quét %d lần · %d lượt xuất · %d file ghi thành công"):format(SCc.stats.scans,SCc.stats.exportRuns,SCc.stats.filesOk),color=PALETTE.muted},
            {text="Mục EXPORT: "..table.concat(names,"  "),color=PALETTE.muted},
        })
    end

    -- ---- kiem thu bo sung ----
    RUM.Tests.add("v10.lint: chan getgenv / hookfunction / setclipboard / request",function()
        local cases={{"local g=getgenv()\nreturn {}","getgenv"},{"hookfunction(print,print)\nreturn {}","hookfunction"},
            {"setclipboard('x')\nreturn {}","setclipboard"},{"request({Url='x'})\nreturn {}","request"}}
        for _,cs in ipairs(cases) do
            local hit=false
            for _,f in ipairs(V10.lint(cs[1],{})) do if f.rule=="forbidden_api" then hit=true end end
            if not hit then return false,"khong chan "..cs[2] end
        end
        return true
    end)
    RUM.Tests.add("storage: ghi nguyen tu, doc lai, xoa tmp",function()
        local S=RUM.Storage
        if not S.available() then return "skip","executor khong co file API" end
        local n="RUM_SELFTEST2.json"
        local ok=S.writeJson(n,{a=1},{atomic=true})
        local d=S.readJson(n)
        local tmpLeft=S.exists(n..".tmp")
        S.delete(n);S.delete(n..".tmp")
        return (ok and d and d.a==1 and not tmpLeft) or false,"ghi nguyen tu loi"
    end)
    RUM.Tests.add("storage: readJson roi ve ban .tmp khi file chinh hong",function()
        local S=RUM.Storage
        if not S.available() then return "skip","executor khong co file API" end
        local n="RUM_SELFTEST3.json"
        S.write(n,"{khong hop le",{raw=true})
        S.write(n..".tmp",'{"ok":1}',{raw=true})
        local d=S.readJson(n)
        S.delete(n);S.delete(n..".tmp")
        return (d and d.ok==1) or false,"khong doc duoc ban tmp"
    end)
    RUM.Tests.add("config.scanner: nguong bo nho duoc chan 200..8000",function()
        local hi,lo,none={memSoftLimitMB=99999},{memSoftLimitMB=1},{}
        RUM.Config.validators.scanner(hi);RUM.Config.validators.scanner(lo);RUM.Config.validators.scanner(none)
        return (hi.memSoftLimitMB==8000 and lo.memSoftLimitMB==200 and none.memSoftLimitMB==RUM.Config.defaults.scanner.memSoftLimitMB) or false,"clamp"
    end)
    RUM.Tests.add("metrics: token uoc luong va token do API bao",function()
        local M=RUM.Metrics
        local a,b,c=M.aiTokens,M.aiCallsReported,M.aiBytes
        M.noteTokens(1000,4000);M.noteTokens(nil,400)
        local ok=(M.aiTokens==a+1100 and M.aiCallsReported==b+1 and M.aiBytes==c+4400)
        M.aiTokens,M.aiCallsReported,M.aiBytes=a,b,c
        return ok or false,"token"
    end)
    RUM.Tests.add("v10: hang doi uu tien sua loi truoc review",function()
        local old=V10.state.candidates
        V10.state.candidates={a={status="STATIC_PASS"},b={status="STATIC_FAIL",round=0},c={status="STATIC_FAIL",round=1}}
        local q=V10.priorityQueue()
        V10.state.candidates=old
        return (q[1].name=="b" and q[2].name=="c" and q[3].name=="a") or false,"thu tu"
    end)

    -- ---- giu bo nho duoi nguong mem: bo lan quet cu nhat khi vuot ----
    task.spawn(function()
        while not closed do
            task.wait(10)
            if closed then break end
            local limit=RUM.Config.ns.scanner.memSoftLimitMB
            local mb=collectgarbage("count")/1024
            if mb>limit and not busy and #histories>1 then
                table.remove(histories)
                if selectedIndex>#histories then selectedIndex=#histories end
                pcall(collectgarbage,"collect")
                log("WARN",("Bộ nhớ %.0f MB vượt ngưỡng mềm %d MB: đã bỏ lần quét cũ nhất khỏi bộ nhớ (còn %d)."):format(mb,limit,#histories))
                pcall(renderHistory)
            end
        end
    end)
end

    -- ---- Tu kiem tra ----
    local runTestBtn=button(testFrame,"CHẠY TỰ KIỂM TRA (hồi quy tại runtime)",UDim2.fromOffset(0,0),UDim2.new(1,-2,0,34),PALETTE.greenDark)
    runTestBtn.LayoutOrder=0
    runTestBtn.TextSize=11
    local function renderTest()
        if closed or UIX.mode~="selftest" then return end
        local card=newCards(testFrame,"TestCard",0)
        local res=RUM.Tests.last
        if not res then
            card("CHƯA CHẠY",{{text="Chưa có kết quả. Không có chức năng nào được coi là PASS cho tới khi bài kiểm tra thực sự chạy trong executor.",color=PALETTE.amber}})
            return
        end
        local rows={{text=("Chạy lúc %s: PASS %d · FAIL %d · SKIP %d (SKIP = không đủ điều kiện chạy, KHÔNG tính là đạt)"):format(res.at,res.pass,res.fail,res.skip),color=res.fail>0 and PALETTE.red or PALETTE.green}}
        for _,r in ipairs(res.rows) do
            rows[#rows+1]={text=("[%s] %s%s"):format(r.status,clipText(r.name,60),r.note~="" and (" — "..clipText(r.note,60)) or ""),
                color=r.status=="PASS" and PALETTE.green or (r.status=="FAIL" and PALETTE.red or PALETTE.muted)}
        end
        card("KẾT QUẢ KIỂM THỬ HỒI QUY",rows)
    end
    UIX.render.selftest=renderTest
    on(runTestBtn.MouseButton1Click,function()
        if closed then return end
        if busy or RUM.V11.exporting or RUM.V11.testsRunning or (V7.rec and (V7.rec.active or V7.rec.finalizing)) or (V7.fs and V7.fs.phase~="idle") then
            updateStatus("Dừng tác vụ hiện tại trước khi tự kiểm tra.",true);return
        end
        RUM.V11.testsRunning=true
        task.spawn(function()
            local ok,res=pcall(RUM.Tests.runAll)
            RUM.V11.testsRunning=false
            if not ok or type(res)~="table" then updateStatus("Tự kiểm tra lỗi.",true);return end
            RUM.V11.regression={status=res.fail==0 and (res.skip==0 and "PASSED" or "PARTIAL") or "FAILED",at=res.at,pass=res.pass,fail=res.fail,skip=res.skip,runBy="user"}
            log(res.fail>0 and "WARN" or "INFO",("Tự kiểm tra: PASS %d · FAIL %d · SKIP %d"):format(res.pass,res.fail,res.skip))
            for _,r in ipairs(res.rows) do if r.status=="FAIL" then log("WARN","Test FAIL: "..r.name.." — "..r.note) end end
            renderTest()
        end)
    end)

    -- ---- bai kiem thu cap giao dien / Master DB / V9 ----
    RUM.Tests.add("ui: 2 tab SCANNER/AI + Cai dat + Debug, moi che do co khung",function()
        local want={"scanner","ai","settings","debug"}
        if #AREAS~=#want then return false,"so khu vuc "..#AREAS end
        for i,id in ipairs(want) do if AREAS[i].id~=id or not navBtns[id] then return false,"thieu "..id end end
        local valid={history=1,layers=1,v9=1,deep=1,obs=1,v10=1,fn=1,debug=1,sys=1,selftest=1}
        for m in pairs(MODE_AREA) do if not valid[m] then return false,"che do la "..m end end
        for m in pairs(valid) do if not MODE_AREA[m] then return false,"che do chua gan khu vuc: "..m end end
        return true
    end)
    RUM.Tests.add("scanner core: du muc xuat da dang ky (ban quet, bao cao thong nhat, master, ai_report, qa, debug)",function()
        for _,id in ipairs({"scan_json","scan_txt","report_md","report_json","master","ai_report","qa","debug"}) do
            if not RUM.Scanner.exporters[id] then return false,"thieu "..id end
        end
        return true
    end)
    RUM.Tests.add("scanner: lich su bi chan theo cau hinh",function()
        return #histories<=MAX_HISTORY or false,"vuot "..MAX_HISTORY
    end)
    RUM.Tests.add("master db: cau truc hop le",function()
        return (type(masterDb)=="table" and type(masterDb.scans)=="table") or false,"masterDb"
    end)
    RUM.Tests.add("v9: summaryCards doc duoc Master DB (chi kiem tra khong loi)",function()
        local ok,cards=pcall(V9.summaryCards,masterDb)
        return (ok and type(cards)=="table") or false,tostring(cards)
    end)

    -- ---- auto-save: tien do khong mat khi AI het han muc / dong cua so / executor dung ----
    task.spawn(function()
        while not closed do
            task.wait(RUM.Config.ns.scanner.autoSaveSeconds)
            if closed then break end
            pcall(RUM.State.saveAll,"autosave")
        end
    end)
    task.spawn(function()
        while not closed do
            if UIX.mode=="sys" then pcall(UIX.render.sys) end
            task.wait(3)
        end
    end)
end

selectTab("history")
renderHistory()
log("INFO","Khởi tạo RUM V10 UNIFIED (core Config/State/Storage dùng chung; 2 tab SCANNER/AI + Cài đặt + Debug (Scanner Core: SCAN · REC · EXPORT); NOT TESTED trong executor; V9 + V10 Orchestrator/3 AI; V9:  + 12 he thong V9 (spec: "..tostring(V9.spec.status)..") / v8.8 (Master DB; 7 lớp + Remote Inventory; session "..tostring(V7.sessionId).."; NOT TESTED). Full / Compact Diagnostics / QA Optional. RemoteLogger tich hop (04c_MODULE_CALLS + 10_REMOTE_LIVE.txt; hook="..tostring(V7.modlog.status).."). writefile="..tostring(type(writefile)=="function").."; appendfile="..tostring(type(appendfile)=="function"))
scanOnce()