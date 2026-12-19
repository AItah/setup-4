function StedAlignApp
%STEDALIGNAPP  Check gold-bead reflection scans (xz, yz) against a physical
%              model of the beam, and suggest mirror moves to centre the beam
%              in the objective's back aperture.
%
%   Run:   StedAlignApp
%   Needs: MATLAB R2019b or newer. No toolboxes.
%
%   1. "Load scans" - pick .fig (best), .mat, or pictures (.png/.jpg/.tif)
%      of a plotted scan. Pictures: values are read from the picture's own
%      colour bar (relative), and you give the axis ranges once.
%   2. Check each scan's type (xz/yz/xy) and wavelength in the table.
%      Untick scans you do not want to use.
%   3. Press "Check scans". Fit mode "Full (crescent fit)" (default): every
%      ticked xz/yz scan is fitted with EVERYTHING free (beam and detection
%      size, flat parts, spherical aberration, coma if ticked, beam and
%      detection offsets, bead), started from the parameters of earlier
%      whole-scan fits (built in, plus your reference and your last fitted
%      scan). A few minutes per scan.
%      "Full fit of selected scan" adds a wide search over strong/weak
%      aberration and offsets for a scan that the seeded fit gets wrong.
%   4. Optional: "Fit reference" on a good scan, and fit mode "Quick": only
%      the misalignments change from the reference (about a minute per
%      scan, less exact).
%   5. "Results": WHAT TO DO is in the bold box at the top; below it, how
%      well each scan is explained and the moves in detail. "Fit" tab:
%      your scan, the fitted model, what is left over, and the model after
%      the move. "Expected" tab: the scan you should get after 1/4, 1/2,
%      3/4 and all of the suggested move (the fitted model with only the
%      beam moved), one row per axis, with the bead's asymmetry and counts.
%
%   TARGET (16 Dec 2026): a straight, symmetric bead with the fibre left
%   as it is, using M1/M2 only. A scan fixes the beam and the detection
%   (fibre) offsets only together, and cannot tell which one is the beam.
%   The bead is straight when the beam's reflection retraces the fibre
%   mode (beam offset = -detection offset); the move that needs is the
%   same whichever fitted offset is really the beam. Counts are a guard.
%   6. "Calibrate": the mirror channel table (which way a + step of each
%      channel moves the bead in an xy scan), and a before/after pair
%      around a translate move: the app then knows the steps exactly.
%
%   Moves are given as channel and sign, e.g. "Ch1 (M1) -60 steps, then
%   Ch3 (M2) + until the bead is back at the same xy position". Moving the
%   M2 channel until the bead returns makes the move a pure translate: the
%   beam then shifts in the back aperture without moving the focus.
%
%   AutoSave folder (row under "Load scans"):
%      "Load latest" loads the newest scan in the folder (a .fig or .mat is
%      preferred to a picture with the same time stamp). Tick "Watch" to
%      check the folder every 10 s and load each new scan as it appears;
%      if a reference is fitted, the new scan is checked straight away and
%      the Results are updated.
%
%   Mirror naming used everywhere:
%      M1 = the walking mirror FARTHER from the sample (earlier in the beam)
%      M2 = the walking mirror CLOSER to the sample
%   A "translate" move turns M1 and M2 by the same angle in opposite
%   directions: the beam shifts sideways without changing angle, which
%   moves it across the back aperture.
%
%   The model (scalar): NA 1.4 oil objective, glass coverslip with AIR
%   above it (total reflection beyond NA 1). Gaussian beam plus a flat
%   part ("pedestal") in the back aperture, the same for the detection
%   mode, spherical aberration and coma (Zernike, rad). The bead is a small
%   patch of the surface whose reflection it changes in amplitude and phase:
%   this gives the dark cone on one side of focus and the bright column on
%   the other. An off-centre beam sees the spherical aberration as coma:
%   this bends the hourglass into a crescent.
%   Do not read the lean angle as a beam offset: in reflection the lean
%   depends on the beam AND the detection offset, and a badly off-centre
%   beam can even look straight. The app fits the whole scan instead.

%% ---------------- state ----------------
S.scans = struct('name',{},'file',{},'type',{},'a',{},'b',{},'I',{}, ...
    'lambda',{},'use',{},'time',{},'absolute',{},'res',{},'fit',{});
S.ref = [];                         % reference model parameters (struct)
S.cal = struct('x',[],'y',[]);      % change of beam offset per step of the M1 channel (translate move)
% Mirror channels: which way a + step moves the bead in an xy scan
% (measured on setup 4, green; rounded to the nearest axis):
S.chan = struct('ch',{1,2,3,4},'mirror',{'M1','M1','M2','M2'},'plus',{'-x','+y','-x','+y'});
S.lastSummary = [];
S.sel = [];                         % selected table row
S.imgAns = [];                      % axis answers for pictures (reused by AutoSave)
S.autoLast = '';                    % newest AutoSave file already loaded
S.busy = false;
DEFAULT_AUTOSAVE = 'G:\My Drive\NV Lab\Control code\Saves\Setup 4\_AutoSave';

%% ---------------- figure and layout ----------------
fig = uifigure('Name','STED alignment analyser','Position',[60 60 1400 840]);
g = uigridlayout(fig,[1 2]);
g.ColumnWidth = {400,'1x'};

L = uigridlayout(g,[10 1]);
L.RowHeight = {34,34,'1x',274,60,34,34,34,34,34};
L.Padding = [6 6 6 6];

uibutton(L,'Text','Load scans...','ButtonPushedFcn',@onLoad);
ga = uigridlayout(L,[1 3]); ga.ColumnWidth = {'1x',80,60}; ga.Padding = [0 0 0 0]; ga.ColumnSpacing = 4;
edAuto = uieditfield(ga,'text','Value',DEFAULT_AUTOSAVE,'Tooltip','AutoSave folder');
uibutton(ga,'Text','Load latest','ButtonPushedFcn',@onLoadLatest);
cbWatch = uicheckbox(ga,'Text','Watch','Value',false,'ValueChangedFcn',@onWatchToggle);
tmr = timer('ExecutionMode','fixedSpacing','Period',10,'BusyMode','drop', ...
    'TimerFcn',@(~,~) onWatchTick());
fig.CloseRequestFcn = @onClose;
tbl = uitable(L,'ColumnName',{'Scan','Type','λ (nm)','Use','Fit'}, ...
    'ColumnEditable',[false true true true false], ...
    'ColumnFormat',{'char',{'xz','yz','xy'},{'532','775'},'logical','char'}, ...
    'ColumnWidth',{170,45,55,40,50}, 'CellEditCallback',@onTableEdit, ...
    'CellSelectionCallback',@onTableSelect);

pnl = uipanel(L,'Title','Setup (edit to match yours)');
pg = uigridlayout(pnl,[11 2]); pg.RowHeight = repmat({21},1,11); pg.ColumnWidth = {'1x',90};
pg.RowSpacing = 3;
fld = struct();
fld.NA    = addNum(pg,'Objective NA',1.4);
fld.nImm  = addNum(pg,'Immersion oil index',1.45);
fld.fObj  = addNum(pg,'Objective focal length (mm)',2.0);
fld.M     = addNum(pg,'Magnification galvo plane → back aperture',4);
fld.L12   = addNum(pg,'Distance M1 → M2 (mm)',150);
fld.shift100 = addNum(pg,'Bead xy shift per 100 M1 steps (µm, 0 = unknown)',0);
fld.sat   = addNum(pg,'SPCM saturation warning (kcps)',2000);
fld.target= addNum(pg,'Smallest move to suggest (fraction of aperture)',0.05);
uilabel(pg,'Text','Also fit coma (test for tilted optics)');
cbComa = uicheckbox(pg,'Text','','Value',false);
uilabel(pg,'Text','Fit mode for "Check scans"');
ddMode = uidropdown(pg,'Items',{'Full (crescent fit)','Quick (needs reference)'},'Value','Full (crescent fit)');
uilabel(pg,'Text','Optimiser steps per start');
fld.effort = uieditfield(pg,'numeric','Value',800,'Limits',[50 5000],'RoundFractionalValues','on');

lblRef = uilabel(L,'Text','No reference yet: select a good scan and press "Fit reference".', ...
    'WordWrap','on','FontSize',11);
uibutton(L,'Text','Fit reference (selected scan)','ButtonPushedFcn',@onFitRef);
uibutton(L,'Text','Check scans','FontWeight','bold','ButtonPushedFcn',@onCheck);
uibutton(L,'Text','Full fit of selected scan (slow, everything free)','ButtonPushedFcn',@onFullFit);
uibutton(L,'Text','Show fit of selected scan (Fit tab)','ButtonPushedFcn',@onShowFit);
uibutton(L,'Text','Save report...','ButtonPushedFcn',@onExport);

T = uitabgroup(g);
tScan = uitab(T,'Title','Scan');
tRes  = uitab(T,'Title','Results');
tFit  = uitab(T,'Title','Fit');
tExp  = uitab(T,'Title','Expected');
tCal  = uitab(T,'Title','Calibrate');

gs = uigridlayout(tScan,[2 1]); gs.RowHeight = {'1x',60};
axScan = uiaxes(gs);
lblScan = uilabel(gs,'Text','Load scans, then click a row in the table.','WordWrap','on');

gr = uigridlayout(tRes,[2 1]); gr.RowHeight = {60,'1x'};
lblAct = uilabel(gr,'Text','WHAT TO DO: load scans, fit a reference, then press "Check scans".', ...
    'FontWeight','bold','FontSize',15,'WordWrap','on','VerticalAlignment','top', ...
    'BackgroundColor',[1 0.93 0.6]);
txtRes = uitextarea(gr,'Editable','off','FontName','Consolas','FontSize',12);

gp = uigridlayout(tFit,[2 4]); gp.RowHeight = {'1x',60};
axF = gobjects(1,4);
for ic = 1:4, axF(ic) = uiaxes(gp); end
lblFit = uilabel(gp,'Text','Fit a scan, select it, then press "Show fit".','WordWrap','on');
lblFit.Layout.Column = [1 4];

% Expected: one row per axis (X from the latest xz scan, Y from the latest
% yz scan): your scan, the model now, then the model after 1/4, 1/2, 3/4
% and all of the suggested move.
ge = uigridlayout(tExp,[3 6]); ge.RowHeight = {'1x','1x',70};
ge.ColumnSpacing = 4; ge.RowSpacing = 4;
axE = gobjects(2,6);
for ir = 1:2
    for ic = 1:6
        axE(ir,ic) = uiaxes(ge); axE(ir,ic).Layout.Row = ir; axE(ir,ic).Layout.Column = ic;
    end
end
lblExp = uilabel(ge,'Text','Press "Check scans": the expected scans along the suggested move appear here.', ...
    'WordWrap','on','VerticalAlignment','top');
lblExp.Layout.Row = 3; lblExp.Layout.Column = [1 6];

gc = uigridlayout(tCal,[9 2]); gc.ColumnWidth = {300,'1x'};
gc.RowHeight = {24,130,30,30,30,30,30,30,'1x'};
h = uilabel(gc,'Text','Mirror channels: where a + step moves the bead in an xy scan (edit if you re-measure)', ...
    'FontWeight','bold'); h.Layout.Column = [1 2];
chanTbl = uitable(gc,'ColumnName',{'Channel','Mirror','+ step moves the bead'}, ...
    'Data',[{S.chan.ch}' {S.chan.mirror}' {S.chan.plus}'], ...
    'ColumnEditable',[false false true],'ColumnFormat',{'numeric','char',{'+x','-x','+y','-y'}}, ...
    'ColumnWidth',{70,70,170},'CellEditCallback',@onChanEdit);
chanTbl.Layout.Column = [1 2];
h = uilabel(gc,'Text',['Translate calibration: move the M1 channel of one axis, bring the bead back to the same ' ...
    'xy position with the M2 channel, scan the same bead before and after.'],'FontWeight','bold','WordWrap','on');
h.Layout.Column = [1 2];
uilabel(gc,'Text','Scan before the move');  ddBefore = uidropdown(gc,'Items',{'-'});
uilabel(gc,'Text','Scan after the move');   ddAfter  = uidropdown(gc,'Items',{'-'});
uilabel(gc,'Text','Axis you moved');        ddAxis   = uidropdown(gc,'Items',{'x','y'});
uilabel(gc,'Text','Steps on the M1 channel of that axis (signed, e.g. -60)'); edSteps = uieditfield(gc,'numeric','Value',-60);
uibutton(gc,'Text','Compute calibration','ButtonPushedFcn',@onCalibrate);
lblCal = uilabel(gc,'Text','No calibration yet.','WordWrap','on');

%% ======================================================================
%% callbacks
%% ======================================================================
    function onLoad(~,~)
        [f,p] = uigetfile({'*.fig;*.mat;*.png;*.jpg;*.jpeg;*.tif;*.tiff', ...
            'Scans (*.fig, *.mat, images)'},'Select scans','MultiSelect','on');
        if isequal(f,0), return; end
        if ischar(f), f = {f}; end
        S.imgAns = [];                % ask the picture axes again for a manual load
        loadFiles(fullfile(p,f));
    end

    function added = loadFiles(paths)
        % read the files, add them to the table; returns the new table rows
        added = [];
        d = uiprogressdlg(fig,'Title','Loading','Message','Reading scans...');
        files0 = {S.scans.file};
        for k = 1:numel(paths)
            d.Value = k/numel(paths); d.Message = paths{k};
            if any(strcmp(files0,paths{k})), continue; end      % already loaded
            try
                [s,S.imgAns] = readScan(paths{k},S.imgAns);
                if ~isempty(s), S.scans(end+1) = s; end %#ok<AGROW>
            catch err
                uialert(fig,sprintf('%s:\n%s',paths{k},err.message),'Could not read');
            end
        end
        close(d);
        if ~isempty(S.scans)
            [~,o] = sort([S.scans.time]); S.scans = S.scans(o);
            added = find(~ismember({S.scans.file},files0));
        end
        refreshTable();
    end

    function onLoadLatest(~,~)
        [f,err] = latestScanFile(edAuto.Value);
        if isempty(f), uialert(fig,err,'AutoSave'); return; end
        S.autoLast = f;
        loadFiles({f});
    end

    function onWatchToggle(~,~)
        if cbWatch.Value
            if ~isfolder(edAuto.Value)
                uialert(fig,sprintf('Folder not found:\n%s',edAuto.Value),'AutoSave');
                cbWatch.Value = false; return;
            end
            if isempty(S.autoLast), S.autoLast = latestScanFile(edAuto.Value); end   % only NEW scans from now on
            if strcmp(tmr.Running,'off'), start(tmr); end
        else
            if strcmp(tmr.Running,'on'), stop(tmr); end
        end
    end

    function onWatchTick()
        if S.busy || ~isvalid(fig), return; end
        f = latestScanFile(edAuto.Value);
        if isempty(f) || strcmp(f,S.autoLast), return; end
        S.busy = true; cleanup = onCleanup(@() setNotBusy()); %#ok<NASGU>
        pause(2);                                % let the control code finish writing
        S.autoLast = f;
        added = loadFiles({f});
        if ~isempty(added) && ~isempty(S.ref)
            checkScans(added);
        end
    end

    function setNotBusy()
        S.busy = false;
    end

    function onClose(~,~)
        try, stop(tmr); delete(tmr); catch, end
        delete(fig);
    end

    function onTableEdit(~,ev)
        r = ev.Indices(1); col = ev.Indices(2);
        switch col
            case 2, S.scans(r).type = ev.NewData;
            case 3, S.scans(r).lambda = str2double(ev.NewData);
            case 4, S.scans(r).use = logical(ev.NewData);
        end
        S.scans(r).res = []; S.scans(r).fit = [];
        refreshTable(false);
        showScan(r);
    end

    function onTableSelect(~,ev)
        if isempty(ev.Indices), return; end
        S.sel = ev.Indices(1);
        showScan(S.sel);
    end

    function onFitRef(~,~)
        if isempty(S.sel) || S.sel > numel(S.scans)
            uialert(fig,'Click a good xz or yz scan in the table first.','No scan selected'); return;
        end
        s = S.scans(S.sel);
        if strcmp(s.type,'xy'), uialert(fig,'The reference must be an xz or yz scan.','xy scan'); return; end
        prm = getPrm();
        d = uiprogressdlg(fig,'Title','Fitting reference','Message','Trying starting points...', ...
            'Cancelable','on');
        D = prepScan(s);
        wasBusy = S.busy; S.busy = true;
        try
            [Pm,c] = fitReference(D,s.lambda/1000,prm,cbComa.Value,d);
        catch err
            S.busy = wasBusy; close(d); uialert(fig,err.message,'Fit failed'); return;
        end
        S.busy = wasBusy;
        close(d);
        if isempty(Pm), return; end
        Pm.zOff = Pm.z0 - D.zb;               % bead focus relative to the band peak
        S.ref = Pm; S.ref.from = s.name; S.ref.explained = 1 - c;
        S.scans(S.sel).fit = struct('P',Pm,'cost',c);
        lblRef.Text = sprintf(['Reference: %s (%.0f%% explained). Beam %.2f, detection %.2f (+%.2f flat), ' ...
            'spherical %.2f rad, coma %.2f rad, bead patch %.2f µm.'], s.name, 100*(1-c), Pm.fill, Pm.dfill, ...
            Pm.pd, Pm.sph, Pm.coma, Pm.rho);
        refreshTable(false);
        showFit(S.sel);
    end

    function onCheck(~,~)
        if isempty(S.scans), uialert(fig,'Load scans first.','Nothing to check'); return; end
        if startsWith(ddMode.Value,'Quick') && isempty(S.ref)
            uialert(fig,['Quick mode needs a reference (select a good scan, press "Fit reference"), ' ...
                'or switch the fit mode to Full.'],'No reference'); return;
        end
        checkScans(find([S.scans.use]));
    end

    function checkScans(idx)
        prm = getPrm();
        idx = idx([S.scans(idx).use]);
        if isempty(idx), return; end
        wasBusy = S.busy; S.busy = true;               % keep the AutoSave watch out meanwhile
        d = uiprogressdlg(fig,'Title','Checking scans','Message','','Cancelable','on');
        for n = 1:numel(idx)
            k = idx(n);
            if d.CancelRequested, break; end
            d.Message = sprintf('%s  (%d of %d)',S.scans(k).name,n,numel(idx));
            d.Value = (n-1)/numel(idx);
            S.scans(k).res = analyseScan(S.scans(k),prm);
            if ~strcmp(S.scans(k).type,'xy'), fitOne(k,prm,d); end
            refreshTable(false);
        end
        close(d);
        refreshResults(prm);
        S.busy = wasBusy;
        T.SelectedTab = tRes;
    end

    function refreshResults(prm)
        % Results text, the bold WHAT TO DO box, and the Expected tab.
        S.lastSummary = summarise(prm);
        txtRes.Value = S.lastSummary.text;
        acts = S.lastSummary.actions;
        lblAct.Text = strjoin([{'WHAT TO DO:'}, acts],newline);
        w = max(lblAct.Position(3), fig.Position(3) - 440);      % box width (px)
        cpl = max(50,floor(w/7.8));                              % characters per line (15 pt bold)
        nl = 1 + sum(max(1,ceil(cellfun(@numel,acts)/cpl)));     % lines, with wrapping
        gr.RowHeight = {19*nl + 14,'1x'};
        updateExpected(prm);
    end

    function onFullFit(~,~)
        % Everything free for one scan: beam and detection size, flat parts,
        % spherical aberration (and coma if ticked), offsets, bead. Many
        % starting points. Slow (several minutes) but the best match.
        if isempty(S.sel) || S.sel > numel(S.scans)
            uialert(fig,'Click an xz or yz scan in the table first.','No scan selected'); return;
        end
        s = S.scans(S.sel);
        if strcmp(s.type,'xy'), uialert(fig,'Full fit works on xz or yz scans.','xy scan'); return; end
        prm = getPrm();
        d = uiprogressdlg(fig,'Title','Full fit','Message','Trying starting points...','Cancelable','on');
        D = prepScan(s);
        wasBusy = S.busy; S.busy = true;
        try
            [Pm,c] = fitFull(D,s.lambda/1000,prm,seedsFromApp(S.sel,D),cbComa.Value,round(fld.effort.Value),d);
        catch err
            S.busy = wasBusy; close(d); uialert(fig,err.message,'Fit failed'); return;
        end
        S.busy = wasBusy; close(d);
        if isempty(Pm), return; end
        S.scans(S.sel).fit = struct('P',Pm,'cost',c,'key',['thorough|' fitKey(prm)],'zb',D.zb,'mode','full fit (thorough)');
        S.scans(S.sel).res = analyseScan(s,prm);
        refreshTable(false);
        refreshResults(prm);
        showFit(S.sel);
    end

    function k = fitKey(prm)
        k = sprintf('%.4f|%d|%d',prm.nImm,cbComa.Value,round(fld.effort.Value));
    end

    function fitOne(k,prm,d)
        % fit scan k in the chosen mode, unless it is already fitted that way
        isFull = startsWith(ddMode.Value,'Full');
        if isFull, key = ['seeded|' fitKey(prm)];
        else, key = ['quick|' fitKey(prm) '|' S.ref.from]; end
        f0 = S.scans(k).fit;
        if ~isempty(f0) && isfield(f0,'key') && (strcmp(f0.key,key) || startsWith(f0.key,'thorough|')), return; end
        D = prepScan(S.scans(k)); lam = S.scans(k).lambda/1000;
        msg = ''; if ~isempty(d), msg = d.Message; end
        if isFull
            [Pm,c] = fitSeeded(D,lam,prm,seedsFromApp(k,D),cbComa.Value,round(fld.effort.Value),d,msg);
            mode = 'full (crescent fit)';
        else
            [Pm,c] = fitScan(D,lam,prm,S.ref,cbComa.Value,round(fld.effort.Value),d);
            mode = 'quick';
        end
        S.scans(k).fit = struct('P',Pm,'cost',c,'key',key,'zb',D.zb,'mode',mode);
    end

    function sd = seedsFromApp(k,D) %#ok<INUSD>
        % extra starting points: the reference, and the most recent other
        % fitted scan of the same type (setups drift slowly)
        sd = {};
        if ~isempty(S.ref), sd{end+1} = S.ref; end
        for i = numel(S.scans):-1:1
            f = S.scans(i).fit;
            if i ~= k && ~isempty(f) && isfield(f,'zb') && strcmp(S.scans(i).type,S.scans(k).type)
                Q = f.P; Q.zOff = f.P.z0 - f.zb; sd{end+1} = Q; break; %#ok<AGROW>
            end
        end
    end

    function onShowFit(~,~)
        if isempty(S.sel), uialert(fig,'Select a scan in the table.','No scan selected'); return; end
        if isempty(S.scans(S.sel).fit)
            uialert(fig,'This scan has not been fitted yet (press "Check scans").','Not fitted'); return;
        end
        showFit(S.sel);
    end

    function onExport(~,~)
        if isempty(S.lastSummary), uialert(fig,'Run "Check scans" first.','No report'); return; end
        [f,p] = uiputfile('sted_alignment_report.txt');
        if isequal(f,0), return; end
        fid = fopen(fullfile(p,f),'w');
        fprintf(fid,'%s\n',S.lastSummary.text{:});
        fclose(fid);
    end

    function onCalibrate(~,~)
        prm = getPrm();
        names = {S.scans.name};
        kb = find(strcmp(names,ddBefore.Value),1); ka = find(strcmp(names,ddAfter.Value),1);
        if isempty(kb) || isempty(ka), lblCal.Text = 'Pick both scans.'; return; end
        if startsWith(ddMode.Value,'Quick') && isempty(S.ref), lblCal.Text = 'Quick mode needs a reference (or use Full mode).'; return; end
        ax = ddAxis.Value; n = edSteps.Value;
        want = [ax 'z'];
        if ~strcmp(S.scans(kb).type,want) || ~strcmp(S.scans(ka).type,want)
            lblCal.Text = sprintf('For axis %s, use two %s scans.',ax,want); return;
        end
        if n == 0, lblCal.Text = 'Steps must not be 0.'; return; end
        d = uiprogressdlg(fig,'Title','Calibrating','Message','Fitting both scans...','Cancelable','on');
        for k = [kb ka]
            if isempty(S.scans(k).fit), fitOne(k,prm,d); end
        end
        close(d); refreshTable(false);
        du = S.scans(ka).fit.P.ui - S.scans(kb).fit.P.ui;
        [c1,~] = axisChannels(ax);
        S.cal.(ax) = du/n;
        pred = predictedSign(ax);
        agree = ternary(sign(du/n) == pred,'agrees with','is OPPOSITE to');
        lblCal.Text = sprintf(['Axis %s: Ch%d %+g steps (with the M2 channel bringing the bead back) changed the beam ' ...
            'offset by %+.3f → %+.4f of the aperture radius per step. This %s the direction predicted from the ' ...
            'channel table. Saved; the Results now use it.'],ax,c1,n,du,du/n,agree);
        if ~isempty(S.lastSummary), refreshResults(prm); end
    end

%% ======================================================================
%% helpers: GUI
%% ======================================================================
    function h = addNum(parent,label,val)
        uilabel(parent,'Text',label);
        h = uieditfield(parent,'numeric','Value',val);
    end

    function prm = getPrm()
        fn = fieldnames(fld);
        for i = 1:numel(fn), prm.(fn{i}) = fld.(fn{i}).Value; end
        prm.nMed = 1.0;          % bead in air on the coverslip (no index matching)
    end

    function refreshTable(jump)
        if nargin < 1, jump = true; end
        n = numel(S.scans); C = cell(n,5);
        for i = 1:n
            ft = '';
            if ~isempty(S.scans(i).fit), ft = sprintf('%.0f%%',100*(1-S.scans(i).fit.cost)); end
            C(i,:) = {S.scans(i).name, S.scans(i).type, num2str(S.scans(i).lambda), ...
                S.scans(i).use, ft};
        end
        tbl.Data = C;
        names = {S.scans.name}; if isempty(names), names = {'-'}; end
        ddBefore.Items = names; ddAfter.Items = names;
        if n && jump, S.sel = n; showScan(n); end
    end

    function showScan(k)
        s = S.scans(k);
        plotScan(axScan,s.a,s.b,s.I,s.type,s.absolute,s.name);
        txt = sprintf('%s   type %s   λ %d nm', s.name, s.type, s.lambda);
        if ~isempty(s.fit)
            P = s.fit.P;
            txt = sprintf(['%s\nFit: %.0f%% explained.  Beam offset %+.2f, detection offset %+.2f, ' ...
                'spherical %.2f rad, coma %+.2f rad (offsets along the scan axis, fraction of aperture radius).'], ...
                txt, 100*(1-s.fit.cost), P.ui, P.ud, P.sph, P.coma);
        elseif ~isempty(s.res) && isfield(s.res,'lean') && ~isnan(s.res.lean)
            txt = sprintf('%s\nLean %+.1f° (measured; not used for the moves).',txt,s.res.lean);
        end
        lblScan.Text = txt;
        T.SelectedTab = tScan;
    end

    function showFit(k)
        s = S.scans(k); P = s.fit.P;
        D = prepScan(s); lam = s.lambda/1000; prm = getPrm();
        [c,co,Mfit] = fitCost(P,D,lam,prm);
        P0 = P; P0.ui = -P.ud;               % after the suggested move (straight bead)
        M0 = beadModel(P0,D.a,D.z,lam,prm); M0 = co(1)*M0 + co(2);
        lims = [min(D.V(:)) max(D.V(:))];
        plotScan(axF(1),D.a,D.z,D.V,s.type,s.absolute,'your scan');
        plotScan(axF(2),D.a,D.z,Mfit,s.type,s.absolute,sprintf('model (%.0f%% explained)',100*(1-c)));
        plotScan(axF(3),D.a,D.z,D.V - Mfit,s.type,s.absolute,'left over (scan − model)');
        plotScan(axF(4),D.a,D.z,M0,s.type,s.absolute,'model after the move (straight bead)');
        for i = [1 2], caxis(axF(i),lims); end %#ok<CAXIS>   % panel 4 has its own scale (it can be much brighter)
        lblFit.Text = sprintf(['%s: beam offset %+.2f, detection offset %+.2f, spherical %.2f rad, coma %+.2f rad, ' ...
            'beam %.2f / detection %.2f (+%.2f flat) of the aperture, bead patch %.2f µm.'], ...
            s.name, P.ui, P.ud, P.sph, P.coma, P.fill, P.dfill, P.pd, P.rho);
        T.SelectedTab = tFit;
    end

    function updateExpected(prm)
        % Expected tab. Per axis: your scan, the model now, and the model
        % after 1/4, 1/2, 3/4 and all of the suggested move. Only the beam
        % offset changes (a translate move shifts the beam across the back
        % aperture and leaves the focus where it is), so these are what the
        % fit predicts you will see when you rescan the same bead. All six
        % pictures of a row share one colour scale, so brighter is brighter.
        fr = [0.25 0.5 0.75 1]; frTxt = {'1/4','1/2','3/4','all'};
        lt = S.lastSummary.latest; mvs = S.lastSummary.moves;
        notes = {}; used = false(1,2);
        for er = 1:2
            ax = 'xy'; ax = ax(er);
            for ec = 1:6
                cla(axE(er,ec)); colorbar(axE(er,ec),'off'); title(axE(er,ec),'');
                xlabel(axE(er,ec),''); ylabel(axE(er,ec),''); axE(er,ec).FontSize = 9;
                axE(er,ec).Visible = 'off';           % shown again below when it gets a picture
            end
            kk = lt.([ax 'z']);
            if isempty(kk)
                notes{end+1} = sprintf('%s: no fitted %sz scan.',upper(ax),ax); %#ok<AGROW>
                continue;
            end
            used(er) = true;
            s = S.scans(kk); P = s.fit.P; lam = s.lambda/1000;
            D = prepScan(s);
            [c,co,Mfit] = fitCost(P,D,lam,prm);
            pk0 = max(Mfit(:));
            imgs = {D.V, Mfit};
            ttl = {{sprintf('%s: your scan',upper(ax)), sprintf('asym %.2f',beadAsym(D.V,D.a))}, ...
                {'model now', sprintf('asym %.2f, 100%%',beadAsym(Mfit,D.a))}};
            mv = mvs.(ax);
            if 1 - c < 0.8
                notes{end+1} = sprintf('%s: the fit is poor (%.0f%%), so no prediction. Rescan first.',upper(ax),100*(1-c)); %#ok<AGROW>
            elseif isempty(mv)
                notes{end+1} = sprintf('%s: no move: the bead is already as straight as M1/M2 can make it.',upper(ax)); %#ok<AGROW>
            else
                for j = 1:numel(fr)
                    Pj = P; Pj.ui = P.ui + fr(j)*mv.du;
                    Mj = co(1)*beadModel(Pj,D.a,D.z,lam,prm) + co(2);
                    imgs{end+1} = Mj; %#ok<AGROW>
                    if isfinite(mv.n1)
                        st = sprintf('Ch%d %s%d',mv.c1,sgn(mv.sg1),round(abs(fr(j)*mv.n1)));
                    else
                        st = sprintf('%s of the move',frTxt{j});
                    end
                    ttl{end+1} = {st, sprintf('asym %.2f, %.0f%%',beadAsym(Mj,D.a),100*max(Mj(:))/pk0)}; %#ok<AGROW>
                end
                notes{end+1} = sprintf('%s: %s',upper(ax),mv.action); %#ok<AGROW>
            end
            lims = [min(cellfun(@(m) min(m(:)),imgs)) max(cellfun(@(m) max(m(:)),imgs))];
            for ec = 1:numel(imgs)
                axE(er,ec).Visible = 'on';
                plotScan(axE(er,ec),D.a,D.z,imgs{ec},s.type,s.absolute,ttl{ec});
                if diff(lims) > 0, caxis(axE(er,ec),lims); end %#ok<CAXIS>
                colorbar(axE(er,ec),'off');           % same size for all; the range is in the note
            end
            unit = 'kcps'; if ~s.absolute, unit = '(relative)'; end
            notes{end+1} = sprintf('%s row colour scale: %.0f (dark blue) to %.0f %s (yellow), the same in all six pictures.', ...
                upper(ax),lims(1),lims(2),unit); %#ok<AGROW>
        end
        notes{end+1} = ['Each picture is the fitted model with only the beam moved (M2 brings the bead back, so the focus ' ...
            'stays; the fibre is not touched). asym = mirror asymmetry of the bead (0 = symmetric); % = peak counts ' ...
            'of the model now. Rescan after each part: if your scan moves away from these pictures, reverse both channels.'];
        lblExp.Text = strjoin(notes,newline);
        % an axis without a fitted scan gives its room to the other one;
        % the note row is as tall as its text
        rh = {'1x','1x'}; if any(used), rh(~used) = {0}; end
        cpl = max(60,floor((fig.Position(3) - 440)/6.8));
        nl = sum(max(1,ceil(cellfun(@numel,notes)/cpl)));
        ge.RowHeight = [rh, {17*nl + 10}];
    end

    function plotScan(ax,a,b,I,typ,absolute,ttl)
        imagesc(ax,a,b,I); axis(ax,'xy'); axis(ax,'image');
        colormap(ax,parula); cb = colorbar(ax);
        if absolute, cb.Label.String = 'kcps'; else, cb.Label.String = 'relative'; end
        switch typ
            case 'xz', xlabel(ax,'x (µm)'); ylabel(ax,'z (µm)');
            case 'yz', xlabel(ax,'y (µm)'); ylabel(ax,'z (µm)');
            otherwise, xlabel(ax,'x (µm)'); ylabel(ax,'y (µm)');
        end
        title(ax,ttl,'Interpreter','none');
    end

%% ======================================================================
%% summary and recommendation
%% ======================================================================
    function sm = summarise(prm)
        t = {};
        t{end+1} = 'STED alignment check (whole-scan model fit)';
        t{end+1} = sprintf('Fit mode: %s. Oil index %.3f. Coma %s.',ddMode.Value,prm.nImm,ternary(cbComa.Value,'fitted','not fitted'));
        if ~isempty(S.ref)
            t{end+1} = sprintf('Reference: %s, %.0f%% explained. Beam %.2f, detection %.2f (+%.2f flat) of the aperture, spherical %.2f rad.', ...
                S.ref.from, 100*S.ref.explained, S.ref.fill, S.ref.dfill, S.ref.pd, S.ref.sph);
        end
        t{end+1} = 'Offsets: fraction of the back-aperture radius, along the scan''s lateral axis (sign = direction on that axis).';
        t{end+1} = 'Mirrors: M1 = farther from the sample, M2 = closer to the sample.';
        t{end+1} = '';
        t{end+1} = sprintf('%-24s %-3s %-4s %-6s %-7s %-7s %-6s %-6s %-6s %s','scan','typ','λ','fit','beam','detect','sph','coma','lean°','notes');
        latest = struct('xz',[],'yz',[]);
        for k = 1:numel(S.scans)
            s = S.scans(k);
            if ~s.use, continue; end
            notes = {};
            if ~isempty(s.res), notes = s.res.notes; end
            if strcmp(s.type,'xy')
                if ~isempty(s.res)
                    t{end+1} = sprintf('%-24s xy  %-4d spot FWHM %.2f×%.2f µm, tail towards %s %s', ...
                        s.name, s.lambda, s.res.fw(1), s.res.fw(2), s.res.tailDir, strjoin(notes,'; ')); %#ok<AGROW>
                end
                continue;
            end
            if isempty(s.fit), continue; end
            P = s.fit.P; ex = 1 - s.fit.cost;
            if ex < 0.8, notes{end+1} = 'poor fit: check the scan before trusting the numbers'; end %#ok<AGROW>
            ln = NaN; if ~isempty(s.res) && isfield(s.res,'lean'), ln = s.res.lean; end
            t{end+1} = sprintf('%-24s %-3s %-4d %4.0f%%  %+6.2f  %+6.2f  %5.2f  %+5.2f  %+5.1f  %s', ...
                s.name, s.type, s.lambda, 100*ex, P.ui, P.ud, P.sph, P.coma, ln, strjoin(notes,'; ')); %#ok<AGROW>
            latest.(s.type) = k;
        end
        t{end+1} = '';
        t{end+1} = 'Diagnosis and moves (most recent fitted scan of each axis):';
        acts = {};                                  % the WHAT TO DO lines (bold box)
        moves = struct('x',[],'y',[]);              % the suggested move per axis (Expected tab)
        predicted = false;
        for ax = 'xy'
            kk = latest.([ax 'z']);
            if isempty(kk)
                t{end+1} = sprintf('  %s: no fitted %sz scan.',upper(ax),ax); %#ok<AGROW>
                acts{end+1} = sprintf('%s: no fitted %sz scan yet. Load one and press "Check scans".',upper(ax),ax); %#ok<AGROW>
                continue;
            end
            s = S.scans(kk); P = s.fit.P; ex = 1 - s.fit.cost;
            t{end+1} = sprintf('  %s axis (%s, %.0f%% explained):',upper(ax),s.name,100*ex); %#ok<AGROW>
            if ex < 0.8
                t{end+1} = '     The model does not explain this scan well. Rescan (bead centred in the scan, no saturation) before moving anything.'; %#ok<AGROW>
                acts{end+1} = sprintf(['%s: DO NOT MOVE. Rescan first: the model explains only %.0f%% of %s ' ...
                    '(bead centred in the scan, no saturation).'],upper(ax),100*ex,s.name); %#ok<AGROW>
                continue;
            end
            % Target: a straight, symmetric bead with the fibre left as it
            % is (16 Dec 2026). The scan fixes the beam and the detection
            % (fibre) offsets only together: the fit cannot tell which of
            % the two is the beam. The bead is straight and symmetric when
            % the beam's reflection retraces the fibre mode, ui = -ud, and
            % the beam change that needs, -(ui+ud), is the same whichever
            % fitted offset is really the beam. (Centring "the beam", the
            % earlier target, depended on that unknown split, and with the
            % fibre fixed it left the bead leaning.)
            % That sets the direction. How far: the most symmetric model bead
            % along it (the end point above is not always the best, e.g. in
            % full fits that put the beam far off-centre).
            du = -(P.ui + P.ud);
            if abs(du) > prm.target, du = bestMove(s,P,du,prm); end
            if abs(du) <= prm.target
                t{end+1} = '     The bead is as straight as M1/M2 can make it with the fibre as it is. Leave M1/M2 alone on this axis.'; %#ok<AGROW>
                acts{end+1} = sprintf('%s: leave M1/M2 alone (the bead is already as straight as M1/M2 can make it).',upper(ax)); %#ok<AGROW>
            else
                pr = predictMove(s,P,P.ui + du,prm);
                t{end+1} = sprintf(['     Straighten the bead with a translate move (asymmetry %.2f in the scan, %.2f in the model; ' ...
                    '%.2f expected after the move, counts %.0f%% of now - uncertain: the counts depend on which ' ...
                    'fitted offset is the beam, which a scan cannot tell).'],pr.asymScan,pr.asymNow,pr.asymEnd,100*pr.ratio); %#ok<AGROW>
                [tm,mv] = translateMove(prm,du,ax);
                t = [t, tm]; %#ok<AGROW>
                if isempty(mv)
                    acts{end+1} = sprintf('%s: the channel table has no M1/M2 channel for %s (Calibrate tab).',upper(ax),ax); %#ok<AGROW>
                else
                    mv.k = kk; mv.pred = pr; moves.(ax) = mv;
                    gl = sprintf(['Goal: a straight, symmetric bead (asymmetry %.2f now -> %.2f; counts about %.0f%% of ' ...
                        'now, uncertain).'],pr.asymNow,pr.asymEnd,100*pr.ratio);
                    if pr.ratio > 2
                        gl = [gl ' Counts may rise a lot: have the ND filter ready.']; %#ok<AGROW>
                    end
                    acts{end+1} = sprintf('%s: %s  %s',upper(ax),mv.action,gl); %#ok<AGROW>
                    predicted = predicted || ~mv.calibrated;
                end
            end
            if cbComa.Value && abs(P.coma) > 1 && abs(du) <= prm.target
                t{end+1} = sprintf(['     Coma %+.1f rad with a centred beam: not caused by the beam position. Look for a tilted ' ...
                    'or decentred lens, or a tilted dichroic/window in a converging beam.'],P.coma); %#ok<AGROW>
            end
        end
        t{end+1} = '';
        t{end+1} = 'How to do it:';
        t{end+1} = '  1. Note the bead''s xy position (xy scan). Move the M1 channel as given, then move the M2 channel';
        t{end+1} = '     the given way until the bead is back at the same xy position: that is a pure translate.';
        t{end+1} = '  2. Rescan the same bead (same axis), press "Check scans". If the bead got more symmetric (like the';
        t{end+1} = '     Expected tab), continue; if it got less symmetric, use the opposite signs on both channels.';
        t{end+1} = '  3. Put that before/after pair in the Calibrate tab: from then on the number of steps comes from';
        t{end+1} = '     your own measurement.';
        t{end+1} = '  4. Do NOT peak the counts with M1/M2: the target is the bead''s symmetry, the counts are only a';
        t{end+1} = '     guard. The fibre is left as it is.';
        t{end+1} = '  5. Keep the SPCM below ~1-2 Mcps (ND filter) so peaks are not flattened.';
        if ~isempty(moves.x) || ~isempty(moves.y)
            if predicted
                acts{end+1} = ['Direction is predicted, not yet confirmed. Then rescan the same bead and press ' ...
                    '"Check scans": the scan should change like the Expected tab. If it changes the other way, reverse both channels.'];
            else
                acts{end+1} = ['Then rescan the same bead and press "Check scans": the scan should change like the ' ...
                    'Expected tab.'];
            end
        end
        % the actions go first in the report as well
        iM = find(startsWith(t,'Mirrors:'),1);          % header lines differ with and without a reference
        t = [t(1:iM), {'', 'WHAT TO DO:'}, strcat({'  '},acts), t(iM+1:end)];
        sm.text = t; sm.latest = latest; sm.actions = acts; sm.moves = moves;
    end

    function [t,mv] = translateMove(prm,du,ax)
        % Which channels to move, which way, and how far, to change the beam
        % offset by du (fraction of aperture radius, scan axis ax).
        % mv: the same as numbers (empty if the channel table has no M1/M2
        % channel for ax): c1, c2, sg1, sg2 (signs), n1 (signed M1 steps,
        % NaN if the step size is unknown), du (change of the offset),
        % calibrated, action (the one-line instruction).
        %
        % Direction: a translate move (M1 channel, then the M2 channel until
        % the bead is back in the xy scan) changes the fitted beam offset
        % with the SAME sign as the xy bead shift the M1 step gives on its
        % own. (Galvo plane conjugate to the back aperture: the beam shift
        % there follows the M1 tilt; a beam entering the back aperture off
        % axis reaches the focus tilted the other way; the scan-coordinate
        % sign flips cancel.) A calibration replaces this prediction.
        [c1,c2,s1,s2] = axisChannels(ax);
        mv = [];
        if isempty(c1) || isempty(c2)
            t = {sprintf('     No M1 and M2 channel for axis %s in the channel table (Calibrate tab).',ax)}; return;
        end
        cal = S.cal.(ax);
        calibrated = isnumeric(cal) && ~isempty(cal) && cal ~= 0;
        if calibrated
            n1 = du/cal;                           % signed steps on the M1 channel
            sg1 = sign(n1);
        else
            % s1 = bead direction of a + step. The sign is taken apart from
            % the size: with the step size unknown, predictedSteps is NaN
            % and sign(NaN) used to print '+' on both channels whatever the
            % offset's sign (16 Dec 2026).
            sg1 = sign(du)*s1;
            n1 = sg1*predictedSteps(prm,abs(du));
        end
        beadDir = sg1*s1;                          % xy direction the M1 step moves the bead
        sg2 = -beadDir*s2;                         % M2 must move the bead back
        t = {};
        if calibrated
            stepTxt = sprintf('%s%d steps',sgn(sg1),round(abs(n1)));
            t{end+1} = sprintf(['     MOVE (calibrated): Ch%d (M1) %s, then Ch%d (M2) %s until the bead is ' ...
                'back at the same xy position.'],c1,stepTxt,c2,sgn(sg2)); %#ok<AGROW>
        else
            if isfinite(n1) && n1 ~= 0
                stepTxt = sprintf('%s%d steps (estimate)',sgn(sg1),round(abs(n1)));
            else
                stepTxt = sprintf('%s60 steps as a first test (step size unknown)',sgn(sg1));
            end
            t{end+1} = sprintf(['     MOVE: Ch%d (M1) %s, then Ch%d (M2) %s until the bead is back at the same ' ...
                'xy position.'],c1,stepTxt,c2,sgn(sg2)); %#ok<AGROW>
            t{end+1} = sprintf(['     (Ch%d %s moves the bead %s%s in xy; Ch%d %s moves it back. The direction is ' ...
                'predicted, not yet confirmed: check it with the rescan.)'],c1,sgn(sg1),sgn(beadDir),ax,c2,sgn(sg2)); %#ok<AGROW>
        end
        mv = struct('ax',ax,'c1',c1,'c2',c2,'sg1',sg1,'sg2',sg2,'n1',n1,'du',du, ...
            'calibrated',calibrated,'action',sprintf(['MOVE Ch%d (M1) %s, then Ch%d (M2) %s until the bead is ' ...
            'back at the same xy position.'],c1,stepTxt,c2,sgn(sg2)));
    end

    function [c1,c2,s1,s2] = axisChannels(ax)
        % M1 and M2 channel for an axis, and the sign of the bead shift of a + step
        c1 = []; c2 = []; s1 = 0; s2 = 0;
        for i = 1:numel(S.chan)
            pl = S.chan(i).plus;
            if pl(2) ~= ax, continue; end
            sg = 1 - 2*(pl(1) == '-');
            if strcmp(S.chan(i).mirror,'M1') && isempty(c1), c1 = S.chan(i).ch; s1 = sg; end
            if strcmp(S.chan(i).mirror,'M2') && isempty(c2), c2 = S.chan(i).ch; s2 = sg; end
        end
    end

    function p = predictedSign(ax)
        % predicted sign of (change of beam offset) / (M1 channel steps)
        [~,~,s1] = axisChannels(ax); p = s1;
    end

    function n = predictedSteps(prm,u)
        % steps on the M1 channel for an offset u, from the bead xy shift per
        % 100 steps (0 = unknown -> NaN). Bead shift x = f*theta_BA, theta_BA =
        % beta/M; translate: back-aperture shift = M*L12*beta.
        n = NaN;
        if prm.shift100 <= 0, return; end
        betaStep = prm.M*(prm.shift100*1e-3)/(prm.fObj*100);      % rad per step (beam)
        R = prm.NA*prm.fObj;                                       % aperture radius, mm
        beta = u*R/(prm.M*prm.L12);                                % rad needed at M1
        n = beta/betaStep;
    end

    function onChanEdit(~,ev)
        r = ev.Indices(1);
        S.chan(r).plus = ev.NewData;
        if ~isempty(S.lastSummary), refreshResults(getPrm()); end
    end
end   % ===================== end of main app =====================

%% ======================================================================
%% reading files
%% ======================================================================
function [s,imgAns] = readScan(file,imgAns)
if nargin < 2, imgAns = []; end
[~,nm,ext] = fileparts(file);
s = struct('name',nm,'file',file,'type','xz','a',[],'b',[],'I',[], ...
    'lambda',532,'use',true,'time',fileTime(nm),'absolute',true,'res',[],'fit',[]);
switch lower(ext)
    case '.fig'
        f = openfig(file,'invisible');
        c = onCleanup(@() close(f));
        h = findobj(f,'Type','image');
        if isempty(h), h = findobj(f,'Type','surface'); end
        if isempty(h), error('No image or pcolor data in this figure.'); end
        h = h(1); C = double(h.CData);
        X = double(h.XData); Y = double(h.YData);
        if isvector(X) && numel(X) == 2 && size(C,2) > 2, X = linspace(X(1),X(2),size(C,2)); end
        if isvector(Y) && numel(Y) == 2 && size(C,1) > 2, Y = linspace(Y(1),Y(2),size(C,1)); end
        if ~isvector(X), X = X(1,:); end
        if ~isvector(Y), Y = Y(:,1).'; end
        ax = ancestor(h,'axes');
        s.type = typeFromLabels(ax.XLabel.String, ax.YLabel.String, nm);
        s.a = X(:).'; s.b = Y(:).'; s.I = C;
    case '.mat'
        D = load(file);
        if isfield(D,'myStruct') && isfield(D.myStruct,'imageScanResult')
            % AutoSave file of the lab code: mData rows = second axis (z),
            % columns = first axis; mAxesString = 'xz', 'yz' or 'xy'.
            r = D.myStruct.imageScanResult;
            s.I = double(r.mData); s.a = double(r.mFirstAxis(:).'); s.b = double(r.mSecondAxis(:).');
            typ = lower(strtrim(char(r.mAxesString)));
            if any(strcmp(typ,{'xz','yz','xy'})), s.type = typ; else, s.type = typeFromLabels('','',nm); end
            if isfield(D.myStruct,'STEDLaser') && isfield(D.myStruct,'GreenLaser') && ...
                    isfield(D.myStruct.STEDLaser,'switch') && isfield(D.myStruct.GreenLaser,'switch') && ...
                    D.myStruct.STEDLaser.switch && ~D.myStruct.GreenLaser.switch
                s.lambda = 775;
            end
            if numel(s.b) > 1 && s.b(2) < s.b(1), s.b = fliplr(s.b); s.I = flipud(s.I); end
            if numel(s.a) > 1 && s.a(2) < s.a(1), s.a = fliplr(s.a); s.I = fliplr(s.I); end
            return;
        end
        fn = fieldnames(D);
        big = ''; nb = 0;
        for i = 1:numel(fn)
            v = D.(fn{i});
            if isnumeric(v) && ismatrix(v) && min(size(v)) > 3 && numel(v) > nb, big = fn{i}; nb = numel(v); end
        end
        if isempty(big), error('No 2-D data matrix found in the .mat file.'); end
        C = double(D.(big)); [ny,nx] = size(C);
        X = []; Y = [];
        for i = 1:numel(fn)
            v = D.(fn{i});
            if isnumeric(v) && isvector(v)
                if numel(v) == nx && isempty(X), X = double(v(:).'); elseif numel(v) == ny && isempty(Y), Y = double(v(:).'); end
            end
        end
        if isempty(X) || isempty(Y)
            [X,Y,typ,imgAns] = askAxes(nm,nx,ny,imgAns); s.type = typ;
        else
            s.type = typeFromLabels('','',nm);
        end
        s.a = X; s.b = Y; s.I = C;
    otherwise
        [C,ok] = imageToData(file);
        if ~ok, error('Could not find the coloured plot area in the picture.'); end
        [ny,nx] = size(C);
        [X,Y,typ,imgAns] = askAxes(nm,nx,ny,imgAns);
        s.a = X; s.b = Y; s.I = C; s.type = typ; s.absolute = false;
end
% make both axes ascending
if numel(s.b) > 1 && s.b(2) < s.b(1), s.b = fliplr(s.b); s.I = flipud(s.I); end
if numel(s.a) > 1 && s.a(2) < s.a(1), s.a = fliplr(s.a); s.I = fliplr(s.I); end
end

function [f,err] = latestScanFile(folder)
% Newest scan file in the AutoSave folder (and its sub-folders). Of files
% with the same name stem, a .fig or .mat is preferred to a picture.
f = ''; err = '';
if ~isfolder(folder), err = sprintf('Folder not found:\n%s',folder); return; end
exts = {'.fig','.mat','.png','.tif','.tiff','.jpg','.jpeg'};
L = dir(folder); L = L(~[L.isdir]);
if isempty(L), L = dir(fullfile(folder,'**','*.*')); L = L(~[L.isdir]); end
if isempty(L), err = 'No files in the AutoSave folder.'; return; end
[~,~,e] = cellfun(@fileparts,{L.name},'UniformOutput',false);
keep = ismember(lower(e),exts); L = L(keep); e = lower(e(keep));
if isempty(L), err = 'No .fig, .mat or picture files in the AutoSave folder.'; return; end
[~,i] = max([L.datenum]);
[~,stem] = fileparts(L(i).name);
same = arrayfun(@(x) strcmp(regexprep(x.name,'\.[^.]*$',''),stem) && strcmp(x.folder,L(i).folder), L);
rk = cellfun(@(x) find(strcmp(exts,x),1), e);
rk(~same) = Inf;
[~,j] = min(rk);
f = fullfile(L(j).folder,L(j).name);
end

function t = fileTime(nm)
tok = regexp(nm,'(\d{8})_(\d{6})','tokens','once');
if isempty(tok), t = now; else, t = datenum([tok{1} tok{2}],'yyyymmddHHMMSS'); end %#ok<TNOW1,DATNM>
end

function typ = typeFromLabels(xl,yl,nm)
if iscell(xl), xl = xl{1}; end; if iscell(yl), yl = yl{1}; end
xl = lower(strtrim(char(xl))); yl = lower(strtrim(char(yl)));
typ = 'xz';
if ~isempty(xl) && ~isempty(yl)
    p = [xl(1) yl(1)];
    if any(strcmp(p,{'xz','yz','xy'})), typ = p; return; end
end
n = lower(nm);
if contains(n,'yz'), typ = 'yz'; elseif contains(n,'xy'), typ = 'xy'; end
end

function [X,Y,typ,ans0] = askAxes(nm,nx,ny,ans0)
% Ask the axis ranges of a picture. Leave the second axis empty if the plot
% was drawn with equal scales (axis image): it is then worked out from the
% picture. Answer "y" to the last question to reuse the answers for all
% remaining pictures of this load.
if isempty(ans0) || ~strcmpi(strtrim(ans0{6}),'y')
    def = {'xz','-2','2','','','n'};
    if ~isempty(ans0), def = ans0; end
    a = inputdlg({'Scan type (xz, yz or xy)','Lateral axis from (µm)','Lateral axis to (µm)', ...
        'Second axis (z, or y for xy) from (µm)  [empty = equal scale]','Second axis to (µm)  [empty = equal scale]', ...
        'Use these answers for all remaining pictures (y/n)'}, ...
        ['Axes for ' nm],1,def);
    if isempty(a), error('Axes not given.'); end
    ans0 = a;
end
a = ans0;
typ = lower(strtrim(a{1}));
x1 = str2double(a{2}); x2 = str2double(a{3});
X = linspace(x1,x2,nx);
y1 = str2double(a{4}); y2 = str2double(a{5});
if isnan(y1) || isnan(y2)
    dxp = (x2 - x1)/max(nx-1,1);              % equal scale: same µm per pixel
    Y = (0:ny-1)*dxp;
else
    Y = linspace(y1,y2,ny);
end
end

function [C,ok] = imageToData(file)
% Recover relative values from a picture of a plotted scan, using the
% picture's own colour bar (to the right of the plot) when there is one,
% else the parula colour map.
A = imread(file);
if size(A,3) == 1, A = repmat(A,[1 1 3]); end
A = double(A(:,:,1:3))/255;
satur = max(A,[],3) - min(A,[],3);
M = satur > 0.15;                              % coloured pixels
runs = findRuns(mean(M,1) > 0.4);
runs = runs(runs(:,2)-runs(:,1) > 3,:);
if isempty(runs), C = []; ok = false; return; end
[~,w] = max(runs(:,2)-runs(:,1)); c1 = runs(w,1); c2 = runs(w,2);      % widest block = the plot
rr = findRuns(mean(M(:,c1:c2),2).' > 0.5);
[~,w2] = max(rr(:,2)-rr(:,1)); r1 = rr(w2,1); r2 = rr(w2,2);
P = A(r1+1:r2-1, c1+1:c2-1, :);               % inside the frame
% colour bar: the next coloured block to the right of the plot
cb = runs(runs(:,1) > c2,:);
lut = [];
if ~isempty(cb)
    b1 = cb(1,1); b2 = cb(1,2); bx = round((b1+b2)/2);
    rb = findRuns(M(:,bx).');
    if ~isempty(rb)
        [~,w3] = max(rb(:,2)-rb(:,1));
        col = squeeze(mean(A(rb(w3,1)+1:rb(w3,2)-1, max(bx-1,1):min(bx+1,size(A,2)), :),2));
        lut = flipud(col);                     % bottom (min) -> top (max)
    end
end
if size(lut,1) < 16, lut = parula(256); end
% nearest colour-bar entry for each pixel (in chunks to save memory)
pix = reshape(P,[],3); V = zeros(size(pix,1),1); nL = size(lut,1);
for i0 = 1:20000:size(pix,1)
    ii = i0:min(i0+19999,size(pix,1));
    d2 = sum(pix(ii,:).^2,2) + sum(lut.^2,2).' - 2*pix(ii,:)*lut.';
    [~,V(ii)] = min(d2,[],2);
end
C = flipud(reshape((V-1)/(nL-1),size(P,1),size(P,2)));   % row 1 = bottom of the plot
ok = true;
end

function runs = findRuns(m)
m = m(:).';
d = diff([0 m 0]); s = find(d==1); e = find(d==-1)-1; runs = [s(:) e(:)];
end

%% ======================================================================
%% simple measurements (lean, band tilt, fringes, saturation; xy spot)
%% ======================================================================
function r = analyseScan(s,prm)
r = struct('lean',NaN,'bandTilt',NaN,'notes',{{}},'fw',[NaN NaN],'tailDir','-','a0',NaN,'z0',NaN);
I = s.I; a = s.a; b = s.b;
if s.absolute && max(I(:)) > prm.sat
    r.notes{end+1} = sprintf('peak %.0f kcps > %g: SPCM may flatten the peak',max(I(:)),prm.sat);
end
if strcmp(s.type,'xy'), r = analyseXY(s,r); return; end
db = mean(diff(b));
live = std(I,0,2) > 1e-6*max(abs(I(:)));
if nnz(live) >= 8 && nnz(live) < numel(b), I = I(live,:); b = b(live); end
B = median(I,2); R = I - B;
Sg = conv2(abs(R),ones(3)/9,'same');
[~,ix] = max(Sg(:)); [~,ia] = ind2sub(size(Sg),ix);
far = abs(a - a(ia)) > 1.0;
if nnz(far) >= 6, B = median(I(:,far),2); R = I - B; Sg = conv2(abs(R),ones(3)/9,'same'); end
[pk,ix] = max(Sg(:)); [iz,ia] = ind2sub(size(Sg),ix);
r.a0 = a(ia); r.z0 = b(iz);
% lean of the pattern (for information only)
win = abs(a - r.a0) <= 1.0; zs = []; as = []; ws = [];
for j = 1:numel(b)
    if abs(b(j) - r.z0) > 2.0, continue; end
    row = Sg(j,:).*win; e = sum(row.^2);
    if e < 0.02*pk^2*sum(win), continue; end
    zs(end+1) = b(j); as(end+1) = sum(row.^2.*a)/e; ws(end+1) = e; %#ok<AGROW>
end
if numel(zs) >= 4
    w = ws(:)/sum(ws); x = zs(:) - r.z0; y = as(:);
    mx = sum(w.*x); my = sum(w.*y);
    r.lean = atand(sum(w.*(x-mx).*(y-my))/max(sum(w.*(x-mx).^2),eps));
end
% band tilt (sample not level)
cols = find(abs(a - r.a0) > 1.0);
if numel(cols) > 4
    zb = zeros(size(cols));
    for i = 1:numel(cols)
        cI = conv(I(:,cols(i)),ones(3,1)/3,'same'); cI = cI(:).';
        w = max(cI - (min(cI) + 0.5*(max(cI)-min(cI))), 0);
        zb(i) = sum(w.*b)/max(sum(w),eps);
    end
    p = polyfit(a(cols), zb, 1); r.bandTilt = atand(p(1));
    if abs(r.bandTilt) > 2, r.notes{end+1} = 'surface band tilted: level the sample (not the mirrors)'; end
end
% fringes along z in the band profile
if numel(b) > 16
    Bd = B - movmean(B, max(3,round(1.0/abs(db))));
    F = abs(fft(Bd - mean(Bd))).^2; n = numel(Bd); f = (0:n-1)/(n*abs(db));
    ok = f(:) > 1/1.0 & f(:) < 1/0.15 & (1:n).' <= n/2;
    if any(ok)
        [fp,fi] = max(F(:).*ok);
        if fp > 6*median(F(ok))
            r.notes{end+1} = sprintf('fringes every %.2f µm along z: stray reflection reaching the detector',1/f(fi));
        end
    end
end
end

function r = analyseXY(s,r)
I = s.I - median(s.I(:)); I(I<0) = 0;
[X,Y] = meshgrid(s.a,s.b);
[~,ix] = max(I(:)); x0 = X(ix); y0 = Y(ix);
m = (X-x0).^2 + (Y-y0).^2 < 1.0^2; W = I.*m; w = sum(W(:));
if w <= 0, r.notes{end+1} = 'no spot found'; return; end
xc = sum(W(:).*X(:))/w; yc = sum(W(:).*Y(:))/w;
sx = sqrt(sum(W(:).*(X(:)-xc).^2)/w); sy = sqrt(sum(W(:).*(Y(:)-yc).^2)/w);
r.fw = 2.355*[sx sy]; r.a0 = xc; r.z0 = yc;
tx = sum(W(:).*(X(:)-xc).^3)/w; ty = sum(W(:).*(Y(:)-yc).^3)/w;
if hypot(tx,ty) < 1e-4*max(sx,sy)^3, r.tailDir = 'none (symmetric)';
else, r.tailDir = sprintf('%+.0f° (x→, y↑)',atan2d(ty,tx)); end
end

%% ======================================================================
%% physical model
%% ======================================================================
function G = modelGrid()
persistent G0
if isempty(G0)
    N = 128; dx = 0.1;                         % 12.8 µm field, 0.1 µm pixels
    k = 2*pi*[0:N/2-1, -N/2:-1]/(N*dx);
    [G0.KX,G0.KY] = meshgrid(k,k);
    G0.xg = ((0:N-1) - N/2)*dx;
    [G0.XX,G0.YY] = meshgrid(G0.xg,G0.xg);
    G0.N = N; G0.dx = dx;
end
G = G0;
end

function I = beadModel(P,a,z,lam,prm)
% Confocal reflection signal |A|^2 for focus positions z (rows) and lateral
% beam positions a (columns). P: model parameters (see defaultParams).
G = modelGrid(); N = G.N;
n1 = prm.nImm; n2 = prm.nMed; NA = prm.NA; k0 = 2*pi/lam;
kr = hypot(G.KX,G.KY); s1 = kr/(k0*n1); inside = kr <= k0*NA;
u = G.KX/(k0*NA); v = G.KY/(k0*NA); r2 = u.^2 + v.^2;
c = sqrt(max(1 - s1.^2,0));
ab = P.sph*sqrt(5)*(6*r2.^2 - 6*r2 + 1) + P.coma*sqrt(8)*(3*r2 - 2).*u;
amp = inside.*(exp(-((u-P.ui).^2 + v.^2)/P.fill^2) + P.pi).*sqrt(c);
ad  = inside.*(exp(-((u-P.ud).^2 + v.^2)/P.dfill^2) + P.pd).*sqrt(c);
c2 = sqrt(complex(1 - (n1*s1/n2).^2));
rs = (n1*c - n2*c2)./(n1*c + n2*c2); rp = (n2*c - n1*c2)./(n2*c + n1*c2);
Pi = amp.*exp(1i*ab).*(rs - rp)/2;            % illumination, after reflection
Pd = ad.*exp(1i*ab);                          % detection mode
kz = k0*n1*c;
Rr = hypot(G.XX,G.YY);
mask = 1 + (P.mabs*exp(1i*P.mph) - 1)*0.5.*(1 - tanh((Rr - P.rho)/0.03));
Mf = fft2(ifftshift(mask));
Zs = (z(:) - P.z0)*P.flip;
I = zeros(numel(z),numel(a));
for i = 1:numel(Zs)
    ph = exp(-1i*kz*Zs(i));
    Gf = ifft2(Pi.*ph).*ifft2(Pd.*ph);        % field product at the surface
    A = fftshift(ifft2(Mf.*conj(fft2(conj(Gf)))));
    I(i,:) = interp1(G.xg, abs(A(N/2+1,:)).^2, a - P.a0, 'linear', 0);
end
end

function du = bestMove(s,P,du0,prm)
% How far to go: along the move direction du0 (beam offset P.ui -> P.ui +
% f*du0, f = 0.05 .. 1.5, within the model's limits), the change that gives
% the most symmetric model bead while keeping at least half of the counts.
% 0 = no change along du0 makes the bead more symmetric.
D = prepScan(s); lam = s.lambda/1000;
[~,co,Mnow] = fitCost(P,D,lam,prm);
best = beadAsym(Mnow,D.a); pk0 = max(Mnow(:)); fb = 0;
B = paramBounds();
for f = 0.05:0.05:1.5
    u = P.ui + f*du0;
    if u < B.ui(1) || u > B.ui(2), break; end
    Q = P; Q.ui = u;
    M = co(1)*beadModel(Q,D.a,D.z,lam,prm) + co(2);
    if max(M(:)) < 0.5*pk0, continue; end
    A = beadAsym(M,D.a);
    if A < best - 1e-3, best = A; fb = f; end
end
du = fb*du0;
end

function pr = predictMove(s,P,uEnd,prm)
% What the fitted model predicts when only the beam offset changes from
% P.ui to uEnd (a translate move): asymmetry of the scan itself, of the
% model now and after the move, and the peak counts after / now.
D = prepScan(s); lam = s.lambda/1000;
[~,co,Mnow] = fitCost(P,D,lam,prm);
Q = P; Q.ui = uEnd;
Mend = co(1)*beadModel(Q,D.a,D.z,lam,prm) + co(2);
pr.asymScan = beadAsym(D.V,D.a);
pr.asymNow = beadAsym(Mnow,D.a);
pr.asymEnd = beadAsym(Mend,D.a);
pr.ratio = max(Mend(:))/max(max(Mnow(:)),eps);
end

function A = beadAsym(M,a)
% Mirror asymmetry of an xz/yz bead pattern about its own vertical axis:
% the surface band (each row's median) is subtracted, the pattern is
% folded about the axis that matches best (searched within 0.5 um of the
% strongest point), A = sum (left - right)^2 / sum (left^2 + right^2).
% 0 = perfectly symmetric, 1 = nothing in common.
R = M - median(M,2);
[~,ix] = max(abs(R(:))); [~,ia] = ind2sub(size(R),ix);
A = NaN;
for c = a(ia) + (-0.5:0.025:0.5)
    h = min(c - a(1), a(end) - c); if h < 0.6, continue; end
    d = linspace(0,h,50);
    Lf = interp1(a,R.',c - d).'; Rt = interp1(a,R.',c + d).';
    Ac = sum((Lf - Rt).^2,'all')/max(sum(Lf.^2 + Rt.^2,'all'),eps);
    if isnan(A) || Ac < A, A = Ac; end
end
end

function P = defaultParams()
P = struct('fill',0.23,'dfill',0.6,'pi',0,'pd',0.1,'sph',0.6,'coma',0, ...
    'rho',0.35,'mabs',1.0,'mph',1.7,'ui',0,'ud',0,'z0',0,'a0',0,'flip',-1);
end

function D = prepScan(s)
% Data for fitting: unscanned rows dropped, z on a 0.1 µm grid, lateral on
% a grid no finer than 0.05 µm; guesses for the band and bead positions.
I = double(s.I); a = s.a(:).'; b = s.b(:).';
live = std(I,0,2) > 1e-6*max(abs(I(:)));
if nnz(live) >= 8, I = I(live,:); b = b(live); end
if mean(diff(b)) < 0.1
    z = b(1):0.1:b(end); I = interp1(b(:),I,z(:));
else
    z = b;
end
if mean(diff(a)) < 0.05
    ai = a(1):0.05:a(end); I = interp1(a(:),I.',ai(:)).'; a = ai;
end
D.a = a; D.z = z(:).'; D.V = I;
nc = max(3,round(0.15*numel(a)));
band = mean(I(:,1:nc),2) + mean(I(:,end-nc+1:end),2);
[~,iz] = max(band); D.zb = D.z(iz);
dev = sum(abs(I - median(I,2)),1);
dev = conv(dev,ones(1,5)/5,'same'); [~,ia] = max(dev); D.ab = a(ia);
end

function [c,co,M] = fitCost(P,D,lam,prm)
M = beadModel(P,D.a,D.z,lam,prm);
X = [M(:) ones(numel(M),1)];
co = X\D.V(:);
res = X*co - D.V(:);
c = mean(res.^2)/var(D.V(:),1);
if nargout > 2, M = reshape(X*co,size(M)); end
end

function B = paramBounds()
B = struct('fill',[0.08 1.5],'dfill',[0.08 3],'pi',[0 1],'pd',[0 2],'sph',[-8 8], ...
    'coma',[-6 6],'rho',[0.03 1.5],'mabs',[0 10],'mph',[-10 10],'ui',[-0.8 0.8], ...
    'ud',[-0.8 0.8],'z0',[-1e6 1e6],'a0',[-1e6 1e6]);
end

function [P,c] = fitFree(P0,free,D,lam,prm,maxfev,d,msg)
% Nelder-Mead over the named parameters, with bounds as a penalty.
% fminsearch starts with steps of 5% of each start value (tiny for a value
% of 0), so each parameter is rescaled: q = 1 + (p - p0)/step*0.05, and the
% first step of every parameter is the 'step' below.
B = paramBounds();
st = struct('fill',0.05,'dfill',0.1,'pi',0.05,'pd',0.05,'sph',0.2,'coma',0.2,'rho',0.05, ...
    'mabs',0.1,'mph',0.2,'ui',0.1,'ud',0.1,'z0',0.2,'a0',0.1);
p0 = cellfun(@(f) P0.(f), free); sc = cellfun(@(f) st.(f), free)/0.05;
toP = @(q) p0 + (q - 1).*sc;
q0 = ones(size(p0));
    function cc = f(q)
        Pq = P0; pq = toP(q);
        for i = 1:numel(free)
            lim = B.(free{i});
            if pq(i) < lim(1) || pq(i) > lim(2), cc = 9; return; end
            Pq.(free{i}) = pq(i);
        end
        cc = fitCost(Pq,D,lam,prm);
    end
    function stop = outf(~,ov,~)
        stop = false;
        if ~isempty(d) && isvalid(d)
            stop = d.CancelRequested;
            d.Message = sprintf('%s  (step %d, %.0f%% explained)',msg,ov.funccount,100*(1-ov.fval));
        end
    end
opts = optimset('MaxFunEvals',maxfev,'MaxIter',maxfev,'TolX',1e-3,'TolFun',1e-5,'Display','off');
if ~isempty(d), opts = optimset(opts,'OutputFcn',@outf); end
[q,c] = fminsearch(@f,q0,opts);
P = P0; pq = toP(q);
for i = 1:numel(free), P.(free{i}) = pq(i); end
end

function [Pbest,cbest] = fitReference(D,lam,prm,useComa,d)
% Full fit of one good scan: beam, detection, aberrations, bead.
Pbest = []; cbest = Inf;
starts = {};
P = defaultParams(); P.a0 = D.ab;
for flip = [-1 1]
    for dz = [-1 0 1]
        for rho = [0.3 0.45]
            for mabs = [0.5 1 2]
                for mph = [0 1.6 3.1 -1.6]
                    Q = P; Q.flip = flip; Q.z0 = D.zb + dz; Q.rho = rho; Q.mabs = mabs; Q.mph = mph;
                    starts{end+1} = Q; %#ok<AGROW>
                end
            end
        end
    end
end
cs = zeros(1,numel(starts));
for i = 1:numel(starts)
    if ~isempty(d)
        if d.CancelRequested, Pbest = []; return; end
        d.Value = 0.3*i/numel(starts);
        d.Message = sprintf('Trying starting points (%d of %d)...',i,numel(starts));
    end
    cs(i) = fitCost(starts{i},D,lam,prm);
end
[~,o] = sort(cs);
free = {'fill','dfill','pd','sph','rho','mabs','mph','ui','ud','z0','a0'};
if useComa, free{end+1} = 'coma'; end
for j = 1:2
    if ~isempty(d), d.Value = 0.3 + 0.35*(j-1); end
    [Pj,cj] = fitFree(starts{o(j)},free,D,lam,prm,900,d,sprintf('Fitting reference, start %d of 2',j));
    if cj < cbest, Pbest = Pj; cbest = cj; end
    if ~isempty(d) && d.CancelRequested, break; end
end
end

function [Pbest,cbest] = fitFull(D,lam,prm,base,useComa,maxfev,d)
% Full fit of one scan with every model parameter free, from many starting
% points (strong and weak spherical aberration, beam off-centre both ways,
% two beam sizes). This is how the crescent fits were made.
% base: cell of extra seeds (reference, last fit), may be empty
starts = seedStarts(D,base,useComa);
if isempty(base), base = defaultParams(); flips = [-1 1]; zOff = 0;
else, base = base{1}; flips = base.flip; zOff = 0; if isfield(base,'zOff'), zOff = base.zOff; end
end
P = mergeParams(defaultParams(),base); P.a0 = D.ab; P.coma = 0;
for flip = flips
    for sph = [-3 -1.5 0.6 1.5 3]
        for ui = [-0.3 -0.15 0 0.15 0.3]
            for ud = unique([0 ui])
                for fl = [P.fill 0.4]
                    for dz = [-1 0 1]
                        Q = P; Q.flip = flip; Q.sph = sph; Q.ui = ui; Q.ud = ud; Q.fill = fl;
                        Q.z0 = D.zb + zOff + dz;
                        starts{end+1} = Q; %#ok<AGROW>
                    end
                end
            end
        end
    end
end
cs = zeros(1,numel(starts));
for i = 1:numel(starts)
    if ~isempty(d)
        if d.CancelRequested, Pbest = []; cbest = Inf; return; end
        d.Value = 0.3*i/numel(starts);
        d.Message = sprintf('Trying starting points (%d of %d)...',i,numel(starts));
    end
    cs(i) = fitCost(starts{i},D,lam,prm);
end
[~,o] = sort(cs);
free = {'fill','dfill','pd','sph','ui','ud','rho','mabs','mph','z0','a0'};
if useComa, free{end+1} = 'coma'; end
Pbest = []; cbest = Inf;
for j = 1:2
    if ~isempty(d), d.Value = 0.3 + 0.35*(j-1); end
    [Pj,cj] = fitFree(starts{o(j)},free,D,lam,prm,maxfev,d,sprintf('Full fit, start %d of 2',j));
    if cj < cbest, Pbest = Pj; cbest = cj; end
    if ~isempty(d) && d.CancelRequested, break; end
end
end

function S = seedParams()
% Starting points from the whole-scan ("crescent") fits of setup-4 scans
% (oil 1.518, 532 nm). zOff = bead focus position minus the band peak.
L = { ...
 % fill   dfill   pd     sph     coma    rho     mabs    mph     ui       ud      zOff   from
 {0.2300, 0.5881, 0.1407, 0.6171, 0,      0.3565, 1.0064, 1.6832,  0,      0.007,  1.11, '20261201_113550'}
 {0.1591, 0.5786, 0.0809, 1.2083, 0,      0.5123, 0.8899, 1.9089, -0.1816, 0.0041, 1.81, '20261201_113956 (spherical)'}
 {0.1535, 0.5881, 0.1607, 1.0626, -1.534, 0.4642, 0.7954, 1.9797, -0.1866, 0.0024, 1.63, '20261201_113956 (coma)'}
 {0.2645, 0.2698, 0.0001, 1.8147, 0,      0.4465, 0.9230, 1.7833, -0.1264, 0.0053, 2.67, '20261117_105030 (spherical)'}
 {0.2156, 0.5881, 0.0004, 0.3788, -3.506, 0.4351, 0.7535, 1.6502, -0.0032,-0.2392, 0.40, '20261117_105030 (coma)'}};
S = {};
for i = 1:numel(L)
    v = L{i}; P = defaultParams();
    P.fill = v{1}; P.dfill = v{2}; P.pd = v{3}; P.sph = v{4}; P.coma = v{5}; P.rho = v{6};
    P.mabs = v{7}; P.mph = v{8}; P.ui = v{9}; P.ud = v{10}; P.zOff = v{11}; P.flip = -1; P.from = v{12};
    S{end+1} = P; %#ok<AGROW>
end
end

function P = mergeParams(P,Q)
% copy the model fields of Q into P
fn = fieldnames(defaultParams());
for i = 1:numel(fn), if isfield(Q,fn{i}), P.(fn{i}) = Q.(fn{i}); end, end
if isfield(Q,'zOff'), P.zOff = Q.zOff; end
end

function [starts,tag] = seedStarts(D,extra,useComa)
% seeds (built in + extra), each also mirrored (scan leaning the other
% way), placed on this scan's band and bead, three focus offsets each
sd = [seedParams(), extra];
starts = {}; tag = [];
for i = 1:numel(sd)
    P = mergeParams(defaultParams(),sd{i});
    if ~isfield(P,'zOff'), P.zOff = 0; end
    if ~useComa, P.coma = 0; end
    vars = {P};
    if P.ui ~= 0 || P.ud ~= 0 || P.coma ~= 0
        M = P; M.ui = -P.ui; M.ud = -P.ud; M.coma = -P.coma; vars{2} = M;
    end
    for v = 1:numel(vars)
        for dz = [-0.5 0 0.5]
            Q = vars{v}; Q.z0 = D.zb + Q.zOff + dz; Q.a0 = D.ab;
            starts{end+1} = rmfield(Q,'zOff'); tag(end+1) = 10*i + v; %#ok<AGROW>
        end
    end
end
end

function [Pbest,cbest] = fitSeeded(D,lam,prm,extra,useComa,maxfev,d,msg)
% The crescent fit, started from earlier fits: every model parameter free.
[starts,tag] = seedStarts(D,extra,useComa);
cs = zeros(1,numel(starts));
for i = 1:numel(starts)
    if ~isempty(d)
        if d.CancelRequested, Pbest = starts{1}; cbest = Inf; return; end
        d.Message = sprintf('%s: starting points %d of %d',msg,i,numel(starts));
    end
    cs(i) = fitCost(starts{i},D,lam,prm);
end
[~,o] = sort(cs);
pick = o(1); j = find(tag(o) ~= tag(o(1)),1);          % second start from a different seed
if ~isempty(j), pick(2) = o(j); end
free = {'fill','dfill','pd','sph','ui','ud','rho','mabs','mph','z0','a0'};
if useComa, free{end+1} = 'coma'; end
Pbest = starts{o(1)}; cbest = cs(o(1));
for j = 1:numel(pick)
    [Pj,cj] = fitFree(starts{pick(j)},free,D,lam,prm,maxfev,d,sprintf('%s: fit %d of %d',msg,j,numel(pick)));
    if cj < cbest, Pbest = Pj; cbest = cj; end
    if ~isempty(d) && d.CancelRequested, break; end
end
end

function [Pbest,cbest] = fitScan(D,lam,prm,ref,useComa,maxfev,d)
% Fit one scan with the reference: only the misalignments, the aberration
% and the bead contrast change.
Pbest = []; cbest = Inf;
P = ref; P.a0 = D.ab; P.z0 = D.zb + ref.zOff;
best = []; cb = Inf;
for ui = [-0.2 0 0.2]
    for ud = [-0.2 0 0.2]
        for dz = [-0.5 0 0.5]
            Q = P; Q.ui = ui; Q.ud = ud; Q.z0 = P.z0 + dz;
            cq = fitCost(Q,D,lam,prm);
            if cq < cb, cb = cq; best = Q; end
        end
    end
end
free = {'ui','ud','sph','mabs','mph','z0','a0'};
if useComa, free{end+1} = 'coma'; end
msg = ''; if ~isempty(d), msg = d.Message; end
[Pbest,cbest] = fitFree(best,free,D,lam,prm,maxfev,d,msg);
end

function out = sgn(x)
if x < 0, out = '-'; else, out = '+'; end
end

function out = ternary(c,a,b)
if c, out = a; else, out = b; end
end
