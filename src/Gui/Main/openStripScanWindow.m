function openStripScanWindow()
%OPENSTRIPSCANWINDOW Strip scan window, opened by the "new" button together
%   with the SmarAct MCS2 window (openNewScanWindow).
%
%   INTERFACE ONLY (19 Dec 2026): sets up a line, 2D or 3D scan around a
%   centre point. START and STOP are disabled. This window calls no device
%   and never moves the stage.
%
%   CENTRE (um): editable. "Get current centre" (ticked) makes the centre
%     follow the position the SmarAct window last read (taken from that
%     window, not from the controller); the boxes are then greyed.
%   PER AXIS: Order (off / 1 / 2 / 3), Range (um) and Step (nm) are set by
%     the user; Points, From and To (um) = centre -/+ range/2 are shown.
%     Order 1 = strip axis (one Time Tagger read per strip),
%           2 = steps once after each strip,
%           3 = steps once after each 2D image.
%     1 axis on = line, 2 = 2D (any pair), 3 = 3D (2D images repeated
%     along axis 3). An axis that is off stays at the centre value.
%     No number twice and no gaps: an axis that is off is offered only the
%     next free number; turning an axis off renumbers the ones after it.
%   POINTS (shown only): Range or Step changed -> Points =
%     round(Range*1000/Step) + 1 (both ends counted), and Range snaps to
%     Step*(Points-1), so pixels are exactly one step apart.
%   LIMITS: main GUI soft limits (ClassMCS2.ReturnLimits, stored values
%     only) within the hard limits. From / To outside them turn red.
%   OPTIONS: dwell and settle (ms), laser, "Back and forth" (unticked =
%     every strip in the same direction), "Return to centre when done".
%   The plot shows the planned scan area. The time is a rough estimate.
%   Only one window is open at a time; "new" again brings it to the front.
%   It is a uifigure: "close all" does not reach it (hidden handle) and it
%   does not close with the main GUI; close it with its own X button.
%   Force-close from the Command Window:
%     delete(timerfind('Name','NV_LAB_stripScanWindowTimer'));
%     delete(findall(groot,'Tag','NV_LAB_stripScanWindow'));

    WINDOW_TAG = 'NV_LAB_stripScanWindow';
    SMARACT_TAG = 'NV_LAB_newScanWindow';       % openNewScanWindow
    TIMER_NAME = 'NV_LAB_stripScanWindowTimer';
    AXES = 'XYZ';
    MAX_POINTS = 10001;     % per axis
    MAX_DOTS = 2500;        % plot pixel dots only up to this many
    % rough time estimate (guesses until measured on the stage)
    MOVE_MS = 30;           % one pixel move + software, ms
    STRIP_S_SAME = 0.5;     % per strip, same direction (return move + read), s
    STRIP_S_BF = 0.1;       % per strip, back and forth (read), s

    C_ON    = [0.20 0.70 0.30];
    C_OFF   = [0.82 0.82 0.82];
    C_RED   = [0.85 0.15 0.15];
    C_AMBER = [0.85 0.50 0.05];
    C_TEXT  = [0.10 0.10 0.10];
    C_GREY  = [0.60 0.60 0.60];

    % ---- one window only ----
    old = findall(groot, 'Type', 'figure', 'Tag', WINDOW_TAG);
    if ~isempty(old)
        try
            figure(old(1));
        catch
            old(1).Visible = 'on';
        end
        return
    end

    % next to the SmarAct window if the screen is wide enough
    scr = get(groot, 'ScreenSize');
    W = 820; H = 760;
    if scr(3) >= 1060 + W
        figPos = [1060 80 W H];
    else
        figPos = [200 60 W H];
    end

    % =================== build the window ===================
    fig = uifigure('Name', 'new - Strip scan', 'Tag', WINDOW_TAG, ...
        'Position', figPos, 'Color', [0.97 0.97 0.98]);
    root = uigridlayout(fig, [8 1], ...
        'RowHeight', {30, 66, 172, 24, 62, 40, '1x', 22}, ...
        'Padding', [12 10 12 10], 'RowSpacing', 8);

    % header
    hdr = uigridlayout(root, [1 2], 'ColumnWidth', {'fit', '1x'}, 'Padding', [0 0 0 0]);
    uilabel(hdr, 'Text', 'Strip scan', 'FontSize', 18, 'FontWeight', 'bold');
    uilabel(hdr, 'Text', 'Interface only: START is not active yet, nothing is sent to any device', ...
        'FontSize', 12, 'FontColor', C_GREY, 'HorizontalAlignment', 'right');

    % centre
    pnlC = uipanel(root, 'Title', 'Centre (µm)', 'FontWeight', 'bold', 'FontSize', 13, ...
        'BackgroundColor', 'white');
    gC = uigridlayout(pnlC, [1 8], ...
        'ColumnWidth', {'fit', 110, 'fit', 110, 'fit', 110, 'fit', '1x'}, ...
        'Padding', [10 6 10 6], 'ColumnSpacing', 8, 'BackgroundColor', 'white');
    edtC = gobjects(1, 3);
    for iAx = 1:3
        uilabel(gC, 'Text', AXES(iAx), 'FontSize', 16, 'FontWeight', 'bold');
        edtC(iAx) = uieditfield(gC, 'numeric', 'Value', 0, 'ValueDisplayFormat', '%.3f', ...
            'FontSize', 14, 'FontName', 'Consolas', 'HorizontalAlignment', 'right', ...
            'ValueChangedFcn', @(~,~) updateAll());
    end
    chkCur = uicheckbox(gC, 'Text', 'Get current centre', 'Value', true, 'FontSize', 12, ...
        'Tooltip', 'Centre = the position the SmarAct window last read', ...
        'ValueChangedFcn', @(~,~) curChanged());
    lblCur = uilabel(gC, 'Text', '', 'FontSize', 11, 'FontColor', C_GREY);

    % axes table
    pnlA = uipanel(root, 'Title', 'Scan axes', 'FontWeight', 'bold', 'FontSize', 13, ...
        'BackgroundColor', 'white');
    gA = uigridlayout(pnlA, [4 7], ...
        'RowHeight', {20, 32, 32, 32}, ...
        'ColumnWidth', {70, 40, 110, 100, 90, '1x', '1x'}, ...
        'Padding', [10 6 10 8], 'RowSpacing', 6, 'ColumnSpacing', 10, 'BackgroundColor', 'white');
    heads = {'Order', 'Axis', 'Range (µm)', 'Step (nm)', 'Points', 'From (µm)', 'To (µm)'};
    for iCol = 1:numel(heads)
        hHead = uilabel(gA, 'Text', heads{iCol}, 'FontSize', 11, 'FontColor', C_GREY, ...
            'HorizontalAlignment', ternary(iCol >= 6, 'right', 'left'));
        hHead.Layout.Row = 1; hHead.Layout.Column = iCol;
    end
    ddOrd = gobjects(1, 3); edtRange = gobjects(1, 3); edtStep = gobjects(1, 3);
    lblPts = gobjects(1, 3); lblFrom = gobjects(1, 3); lblTo = gobjects(1, 3);
    nPts = zeros(1, 3);     % points per axis (from range and step)
    defRange = [2 2 1]; defStep = [100 100 100];
    wantRange = defRange;   % um, the range the user typed (before snapping)
    for iAx = 1:3
        iRow = iAx + 1;
        ddOrd(iAx) = uidropdown(gA, 'Items', {'off', '1'}, 'Value', 'off', 'FontSize', 13, ...
            'Tooltip', '1 = strip axis, 2 = next, 3 = outermost', ...
            'ValueChangedFcn', @(~,~) orderChanged(iAx));
        ddOrd(iAx).Layout.Row = iRow; ddOrd(iAx).Layout.Column = 1;
        hAx = uilabel(gA, 'Text', AXES(iAx), 'FontSize', 16, 'FontWeight', 'bold');
        hAx.Layout.Row = iRow; hAx.Layout.Column = 2;
        edtRange(iAx) = uieditfield(gA, 'numeric', 'Value', defRange(iAx), ...
            'ValueDisplayFormat', '%.3f', 'Limits', [0 Inf], 'LowerLimitInclusive', 'off', ...
            'FontSize', 14, 'FontName', 'Consolas', 'HorizontalAlignment', 'right', ...
            'ValueChangedFcn', @(~,~) rangeChanged(iAx));
        edtRange(iAx).Layout.Row = iRow; edtRange(iAx).Layout.Column = 3;
        edtStep(iAx) = uieditfield(gA, 'numeric', 'Value', defStep(iAx), ...
            'ValueDisplayFormat', '%g', 'Limits', [0 Inf], 'LowerLimitInclusive', 'off', ...
            'FontSize', 14, 'FontName', 'Consolas', 'HorizontalAlignment', 'right', ...
            'ValueChangedFcn', @(~,~) stepChanged(iAx));
        edtStep(iAx).Layout.Row = iRow; edtStep(iAx).Layout.Column = 4;
        % points: shown only, calculated from range and step
        lblPts(iAx) = uilabel(gA, 'Text', '-', 'FontSize', 14, 'FontName', 'Consolas', ...
            'HorizontalAlignment', 'right', 'Tooltip', 'Range / step + 1 (both ends counted)');
        lblPts(iAx).Layout.Row = iRow; lblPts(iAx).Layout.Column = 5;
        lblFrom(iAx) = uilabel(gA, 'Text', '-', 'FontSize', 14, 'FontName', 'Consolas', ...
            'HorizontalAlignment', 'right');
        lblFrom(iAx).Layout.Row = iRow; lblFrom(iAx).Layout.Column = 6;
        lblTo(iAx) = uilabel(gA, 'Text', '-', 'FontSize', 14, 'FontName', 'Consolas', ...
            'HorizontalAlignment', 'right');
        lblTo(iAx).Layout.Row = iRow; lblTo(iAx).Layout.Column = 7;
    end

    % summary
    lblSum = uilabel(root, 'Text', '', 'FontSize', 14, 'FontWeight', 'bold');

    % options
    pnlO = uipanel(root, 'Title', 'Options', 'FontWeight', 'bold', 'FontSize', 13, ...
        'BackgroundColor', 'white');
    gO = uigridlayout(pnlO, [1 9], ...
        'ColumnWidth', {'fit', 70, 'fit', 70, 'fit', 90, 'fit', 'fit', '1x'}, ...
        'Padding', [10 6 10 6], 'ColumnSpacing', 8, 'BackgroundColor', 'white');
    uilabel(gO, 'Text', 'Dwell (ms)', 'FontSize', 12);
    edtDwell = uieditfield(gO, 'numeric', 'Value', 10, 'ValueDisplayFormat', '%g', ...
        'Limits', [0 Inf], 'LowerLimitInclusive', 'off', 'FontSize', 13, ...
        'Tooltip', 'Gate length per pixel (Pulse Streamer)', 'ValueChangedFcn', @(~,~) updateAll());
    uilabel(gO, 'Text', 'Settle (ms)', 'FontSize', 12);
    edtSettle = uieditfield(gO, 'numeric', 'Value', 5, 'ValueDisplayFormat', '%g', ...
        'Limits', [0 Inf], 'FontSize', 13, ...
        'Tooltip', 'Wait after the stage arrives, before the gate opens', ...
        'ValueChangedFcn', @(~,~) updateAll());
    uilabel(gO, 'Text', 'Laser', 'FontSize', 12);
    % (ddLaser and chkRet are read by START, which is not active yet)
    ddLaser = uidropdown(gO, 'Items', {'Green', 'STED'}, 'Value', 'Green', 'FontSize', 12, ...
        'Tooltip', 'The AOM the Pulse Streamer opens during the gate'); %#ok<NASGU>

    chkBF = uicheckbox(gO, 'Text', 'Back and forth', 'Value', false, 'FontSize', 12, ...
        'Tooltip', 'Unticked: every strip runs in the same direction', ...
        'ValueChangedFcn', @(~,~) updateAll());
    chkRet = uicheckbox(gO, 'Text', 'Return to centre when done', 'Value', true, 'FontSize', 12); %#ok<NASGU>

    % buttons
    gB = uigridlayout(root, [1 3], 'ColumnWidth', {130, 130, '1x'}, 'Padding', [0 0 0 0], ...
        'ColumnSpacing', 10);
    btnStart = uibutton(gB, 'Text', 'START', 'FontSize', 16, 'FontWeight', 'bold', ...
        'FontColor', 'white', 'BackgroundColor', C_OFF, 'Enable', 'off', ...
        'Tooltip', 'Not active yet: interface only');
    uibutton(gB, 'Text', 'STOP', 'FontSize', 16, 'FontWeight', 'bold', ...
        'FontColor', 'white', 'BackgroundColor', C_OFF, 'Enable', 'off', ...
        'Tooltip', 'Not active yet: interface only');
    uilabel(gB, 'Text', 'Not started', 'FontSize', 13, 'FontColor', C_GREY);

    % plan / live plot (in its own panel and grid)
    pnlP = uipanel(root, 'Title', 'Scan area', 'FontWeight', 'bold', 'FontSize', 13, ...
        'BackgroundColor', 'white');
    gP = uigridlayout(pnlP, [1 1], 'Padding', [6 4 6 4], 'BackgroundColor', 'white');
    axPlan = uiaxes(gP);
    axPlan.Box = 'on';
    axPlan.FontSize = 11;
    disableDefaultInteractivity(axPlan);

    % messages
    lblMsg = uilabel(root, 'Text', '', 'FontSize', 12, 'WordWrap', 'on');

    % =================== start ===================
    order = [1 2 0];        % default: 2D XY, strips along X
    lastCentre = nan(1, 3);
    for iAx = 1:3
        calcPoints(iAx);
    end
    refreshOrderItems();
    curChanged();           % pulls the current centre and updates everything

    t = timer('Name', TIMER_NAME, 'Period', 1, 'ExecutionMode', 'fixedSpacing', ...
        'BusyMode', 'drop', 'TimerFcn', @(~,~) safeTick());
    % Close: plain MATLAB calls only (no function of this file), so the
    % window still closes if this file was edited while it was open.
    % Stops and deletes the timer (if any), then the window.
    fig.CloseRequestFcn = @(src,~) cellfun(@feval, { ...
        @() arrayfun(@stop, timerfind('Name', TIMER_NAME)), ...
        @() arrayfun(@delete, timerfind('Name', TIMER_NAME)), ...
        @() delete(src)});
    start(t);

    % =================== callbacks ===================
    function safeTick()
        try
            if isvalid(fig) && chkCur.Value && pullCurrent()
                updateAll();
            end
        catch err
            if isvalid(fig)
                lblCur.Text = ['update error: ' err.message];
            end
        end
    end

    function curChanged()
        on = chkCur.Value;
        set(edtC, 'Enable', ternary(on, 'off', 'on'));
        if on
            pullCurrent();
        else
            lblCur.Text = 'typed by hand';
            lblCur.FontColor = C_GREY;
        end
        updateAll();
    end

    function changed = pullCurrent()
        % Copies the SmarAct window's last read position into the centre.
        % No device call: the value is kept by that window (appdata).
        changed = false;
        sm = findall(groot, 'Type', 'figure', 'Tag', SMARACT_TAG);
        if isempty(sm)
            lblCur.Text = 'SmarAct window not open - centre not updated';
            lblCur.FontColor = C_AMBER;
            return
        end
        p = getappdata(sm(1), 'lastPos');
        tm = getappdata(sm(1), 'lastPosTime');
        if numel(p) ~= 3 || any(isnan(p))
            lblCur.Text = 'no position from the SmarAct window - centre not updated';
            lblCur.FontColor = C_AMBER;
            return
        end
        p = round(p(:)', 3);
        if ~isequal(p, lastCentre)
            for i = 1:3
                edtC(i).Value = p(i);
            end
            lastCentre = p;
            changed = true;
        end
        if isa(tm, 'datetime')
            lblCur.Text = ['current position, read ' char(tm, 'HH:mm:ss')];
        else
            lblCur.Text = 'current position';
        end
        lblCur.FontColor = C_GREY;
    end

    function orderChanged(ax)
        v = ddOrd(ax).Value;
        if strcmp(v, 'off')
            k = order(ax);
            order(ax) = 0;
            if k > 0
                above = order > k;
                order(above) = order(above) - 1;    % no gaps
            end
        else
            order(ax) = str2double(v);
        end
        refreshOrderItems();
        updateAll();
    end

    function refreshOrderItems()
        % An axis that is on offers off and its own number; an axis that is
        % off offers off and the next free number. So no number is used
        % twice and there are no gaps.
        nOn = nnz(order);
        for i = 1:3
            if order(i) > 0
                ddOrd(i).Items = {'off', num2str(order(i))};
                ddOrd(i).Value = num2str(order(i));
            elseif nOn < 3
                ddOrd(i).Items = {'off', num2str(nOn + 1)};
                ddOrd(i).Value = 'off';
            else
                ddOrd(i).Items = {'off'};
                ddOrd(i).Value = 'off';
            end
        end
    end

    function rangeChanged(ax)
        wantRange(ax) = edtRange(ax).Value;     % the range the user typed
        calcPoints(ax);
        updateAll();
    end

    function stepChanged(ax)
        calcPoints(ax);
        updateAll();
    end

    function calcPoints(ax)
        % Points = round(typed range/step) + 1 (2 ... MAX_POINTS); the shown
        % range snaps to step*(points-1), so pixels are exactly one step
        % apart. Always from the TYPED range, so changing the step several
        % times does not drift the range.
        stepUm = edtStep(ax).Value / 1000;
        pts = round(wantRange(ax) / stepUm) + 1;
        pts = min(max(pts, 2), MAX_POINTS);
        nPts(ax) = pts;
        edtRange(ax).Value = stepUm * (pts - 1);
        lblPts(ax).Text = sprintf('%d', pts);
    end

    % =================== state of the form ===================
    function updateAll()
        if ~isvalid(fig)
            return
        end
        centre = [edtC.Value];
        [negLim, posLim, limOk] = getLimits();
        nOn = nnz(order);
        axOrder = zeros(1, nOn);            % axes in scan order (1, 2, 3)
        for k = 1:nOn
            axOrder(k) = find(order == k);
        end
        badAxes = '';

        % rows
        for i = 1:3
            on = order(i) > 0;
            set([edtRange(i) edtStep(i) lblPts(i)], 'FontColor', ternary(on, C_TEXT, C_GREY));
            if on
                half = edtRange(i).Value / 2;
                from = centre(i) - half;
                to = centre(i) + half;
                lblFrom(i).Text = sprintf('%.3f', from);
                lblTo(i).Text = sprintf('%.3f', to);
                out = from < negLim(i) || to > posLim(i);
            else
                lblFrom(i).Text = sprintf('stays at %.3f', centre(i));
                lblTo(i).Text = '';
                out = centre(i) < negLim(i) || centre(i) > posLim(i);
            end
            if out
                badAxes(end+1) = AXES(i); %#ok<AGROW>
                set([lblFrom(i) lblTo(i)], 'FontColor', C_RED);
            else
                set([lblFrom(i) lblTo(i)], 'FontColor', ternary(on, C_TEXT, C_GREY));
            end
        end

        % summary
        if nOn == 0
            lblSum.Text = 'Select axis 1 to set up a scan';
            lblSum.FontColor = C_GREY;
        else
            pts = nPts(axOrder);
            nPix = prod(pts);
            nStrips = nPix / pts(1);
            names = AXES(axOrder);
            switch nOn
                case 1
                    head = sprintf('Line along %s · %d pixels', names(1), nPix);
                case 2
                    head = sprintf('2D %s%s · strips along %s, then %s · %d × %d = %d pixels', ...
                        names(1), names(2), names(1), names(2), pts(1), pts(2), nPix);
                otherwise
                    head = sprintf(['3D · %s%s images (strips along %s, then %s) × %d %s slices', ...
                        ' · %d × %d × %d = %d pixels'], names(1), names(2), names(1), names(2), ...
                        pts(3), names(3), pts(1), pts(2), pts(3), nPix);
            end
            perStrip = ternary(chkBF.Value, STRIP_S_BF, STRIP_S_SAME);
            tSec = nPix * (edtDwell.Value + edtSettle.Value + MOVE_MS) / 1000 + nStrips * perStrip;
            lblSum.Text = sprintf('%s · about %s', head, fmtDuration(tSec));
            lblSum.FontColor = C_TEXT;
            lblSum.Tooltip = sprintf(['Rough estimate: per pixel dwell + settle + %d ms (move), ', ...
                'per strip %.1f s. To be measured on the stage.'], MOVE_MS, perStrip);
        end

        % messages
        msgs = {};
        if ~isempty(badAxes)
            parts = arrayfun(@(c) sprintf('%s allowed %.1f ... %.1f', c, ...
                negLim(AXES == c), posLim(AXES == c)), badAxes, 'UniformOutput', false);
            msgs{end+1} = ['Outside the limits: ' strjoin(parts, '; ')];
        end
        if ~limOk
            msgs{end+1} = 'Main GUI soft limits not available (stage object not found): hard limits used.';
        end
        lblMsg.Text = strjoin(msgs, '   ');
        lblMsg.FontColor = ternary(isempty(badAxes), C_AMBER, C_RED);

        % START stays disabled in this version (interface only)
        btnStart.Enable = 'off';
        btnStart.BackgroundColor = C_OFF;

        drawPlan(centre, axOrder, ~isempty(badAxes));
    end

    function drawPlan(centre, axOrder, isBad)
        % The planned scan area: a line, or the rectangle of axes 1 and 2.
        cla(axPlan);
        hold(axPlan, 'on');
        edgeColor = ternary(isBad, C_RED, [0.15 0.45 0.85]);
        nOn = numel(axOrder);
        if nOn == 0
            title(axPlan, 'No axis selected', 'FontWeight', 'normal');
            xlabel(axPlan, ''); ylabel(axPlan, '');
            hold(axPlan, 'off');
            return
        end
        a1 = axOrder(1);
        v1 = axisPoints(a1, centre);
        if nOn == 1
            plot(axPlan, [v1(1) v1(end)], [0 0], '-', 'Color', edgeColor, 'LineWidth', 2);
            if numel(v1) <= MAX_DOTS
                plot(axPlan, v1, zeros(size(v1)), '.', 'Color', [0.45 0.45 0.45], 'MarkerSize', 8);
            end
            plot(axPlan, centre(a1), 0, '+', 'Color', C_RED, 'MarkerSize', 14, 'LineWidth', 1.5);
            xlabel(axPlan, sprintf('%s (µm)', AXES(a1)));
            ylabel(axPlan, '');
            axPlan.YTick = [];
            axis(axPlan, 'normal');
            pad = max(0.05 * (v1(end) - v1(1)), 1e-3);
            axPlan.XLim = sort([v1(1) v1(end)]) + [-pad pad];
            axPlan.YLim = [-1 1];
            title(axPlan, sprintf('Line along %s, %d points', AXES(a1), numel(v1)), ...
                'FontWeight', 'normal');
        else
            a2 = axOrder(2);
            v2 = axisPoints(a2, centre);
            plot(axPlan, [v1(1) v1(end) v1(end) v1(1) v1(1)], [v2(1) v2(1) v2(end) v2(end) v2(1)], ...
                '-', 'Color', edgeColor, 'LineWidth', 2);
            if numel(v1) * numel(v2) <= MAX_DOTS
                [g1, g2] = meshgrid(v1, v2);
                plot(axPlan, g1(:), g2(:), '.', 'Color', [0.45 0.45 0.45], 'MarkerSize', 6);
            end
            % first strip and its direction
            plot(axPlan, [v1(1) v1(end)], [v2(1) v2(1)], '-', 'Color', C_ON, 'LineWidth', 3);
            plot(axPlan, centre(a1), centre(a2), '+', 'Color', C_RED, 'MarkerSize', 14, 'LineWidth', 1.5);
            xlabel(axPlan, sprintf('%s (µm)', AXES(a1)));
            ylabel(axPlan, sprintf('%s (µm)', AXES(a2)));
            axPlan.YTickMode = 'auto';
            axis(axPlan, 'equal');
            pad = max(0.05 * max(v1(end) - v1(1), v2(end) - v2(1)), 1e-3);
            axPlan.XLim = sort([v1(1) v1(end)]) + [-pad pad];
            axPlan.YLim = sort([v2(1) v2(end)]) + [-pad pad];
            if nOn == 2
                ttl = sprintf('%s%s, %d × %d points (green = first strip)', ...
                    AXES(a1), AXES(a2), numel(v1), numel(v2));
            else
                a3 = axOrder(3);
                v3 = axisPoints(a3, centre);
                ttl = sprintf('%s%s, %d × %d points, repeated at %d %s from %.3f to %.3f µm', ...
                    AXES(a1), AXES(a2), numel(v1), numel(v2), numel(v3), AXES(a3), v3(1), v3(end));
            end
            title(axPlan, ttl, 'FontWeight', 'normal');
        end
        hold(axPlan, 'off');
    end

    function v = axisPoints(ax, centre)
        % The scan points of one axis (um), from -range/2 to +range/2.
        n = nPts(ax);
        v = centre(ax) + linspace(-edtRange(ax).Value / 2, edtRange(ax).Value / 2, n);
    end

    function [negLim, posLim, ok] = getLimits()
        % Main GUI soft limits within the hard limits. Stored values only:
        % ReturnLimits reads the stage object's properties, not the device.
        ok = false;
        negLim = [-Inf -Inf -Inf];
        posLim = [Inf Inf Inf];
        try
            negLim = ClassMCS2.NEGATIVE_HARD_LIMITS;
            posLim = ClassMCS2.POSITIVE_HARD_LIMITS;
            stage = getObjByName(ClassMCS2.NAME);
        catch
            return
        end
        if isempty(stage)
            return
        end
        try
            [sNeg, sPos] = stage.ReturnLimits('xyz');
        catch
            return
        end
        if numel(sNeg) ~= 3 || numel(sPos) ~= 3
            return
        end
        negLim = max(sNeg(:)', negLim);
        posLim = min(sPos(:)', posLim);
        ok = true;
    end
end

% =================== local functions ===================
function out = ternary(cond, a, b)
    if cond
        out = a;
    else
        out = b;
    end
end

function s = fmtDuration(sec)
    if sec < 1
        s = sprintf('%.1f s', sec);
    elseif sec < 60
        s = sprintf('%.0f s', sec);
    elseif sec < 3600
        total = round(sec);
        s = sprintf('%d min %02d s', floor(total / 60), mod(total, 60));
    else
        total = round(sec / 60);    % minutes
        s = sprintf('%d h %02d min', floor(total / 60), mod(total, 60));
    end
end
