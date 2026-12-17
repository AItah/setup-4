classdef LineAlignView < handle
    % LineAlignView - live window for alignStedLine: the plane's xy scan
    % (middle, circle and the scan line), the latest line scan folded at the
    % shadow's centre, the balance against the mirror steps (edges, middle,
    % target), the shadow depth (brightness guard), and in words what is
    % happening.
    %
    %   v = LineAlignView('STED alignment on a bead (line scans)');
    %   v.showXY(img, xv, yv, c, r, lineX, lineY, label)
    %   v.planeStart(name, edge, dimLevel)
    %   v.showLine(pos, p, q, label)
    %   v.points(n, b, depth, kind)       % kind: 0 start, 1 steps +, 2 steps -, 3 to the middle
    %   v.marks(edges, middle, target)
    % The arrow (alignStedLine assess 'arrow' / 'auto' / 'ask', 3 Dec 2026):
    %   v.arrowMode(name, tol, floorLevel); v.showArrow(img, xv, yv, q, label)
    %   (q from beadArrow); v.arrowPath(v) ([x y] arrows in order);
    %   v.lineMode(axName, what, xLabelText) - back to a line plane.
    % The points are joined in the order they were taken: each move from the
    % scan before it, in its direction's colour (the path back and forth).
    % Buttons: STOP (stay here) -> v.stopRequested = 'now';
    %          Finish this plane, then stop -> 'finish'.

    properties (SetAccess = private)
        fig = []
        stopRequested = ''
        explainLog = {}
        explanation = {}
    end

    properties
        onStop = []      % called on STOP (e.g. stop the lab scan that is running)
    end

    properties (Access = private)
        axXY; hImg; hMid; hCirc; hLine; hCbar = []
        axP; hProf; hMirr; hXc; hCore; hBeadMk; hRing = []
        axB; hBs; hBp; hBm; hBg; hEdge = gobjects(0); hMarks = gobjects(0)
        axD; hDs; hDp; hDm; hDg; hDim
    end

    methods
        function obj = LineAlignView(name, axName)
            if nargin < 1 || isempty(name), name = 'STED alignment on a bead (line scans)'; end
            if nargin < 2 || isempty(axName), axName = 'y'; end
            if strcmp(axName, 'x'), sideTxt = 'left'; else, sideTxt = 'lower'; end
            obj.fig = figure('Name', name, 'NumberTitle', 'off', 'Color', 'w', 'Position', [60 40 1250 820], ...
                'CloseRequestFcn', @(f, ~) obj.onClose(f), 'WindowKeyPressFcn', @(~, e) obj.onKey(e));
            holder = uipanel(obj.fig, 'Position', [0 0.28 1 0.72], 'BorderType', 'none', 'BackgroundColor', 'w');
            tl = tiledlayout(holder, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');

            obj.axXY = nexttile(tl, 1);
            obj.hImg = imagesc(obj.axXY, [0 1], [0 1], [0 1; 1 0]);
            axis(obj.axXY, 'image'); set(obj.axXY, 'YDir', 'normal'); colormap(obj.axXY, parula(256));
            hold(obj.axXY, 'on');
            obj.hCirc = plot(obj.axXY, NaN, NaN, 'w:', 'LineWidth', 1.2);
            obj.hLine = plot(obj.axXY, NaN, NaN, 'm-', 'LineWidth', 1.5);
            obj.hMid = plot(obj.axXY, NaN, NaN, 'm+', 'MarkerSize', 14, 'LineWidth', 1.5);
            xlabel(obj.axXY, 'x [\mum]'); ylabel(obj.axXY, 'y [\mum]');
            title(obj.axXY, 'waiting for the xy scan', 'FontWeight', 'normal', 'Interpreter', 'none');

            obj.axP = nexttile(tl, 3); hold(obj.axP, 'on'); grid(obj.axP, 'on');
            obj.hProf = plot(obj.axP, NaN, NaN, '-', 'Color', [0.2 0.45 0.8], 'LineWidth', 1.5);
            obj.hMirr = plot(obj.axP, NaN, NaN, '--', 'Color', [0.85 0.33 0.1], 'LineWidth', 1.2);
            obj.hXc = xline(obj.axP, 0, ':', 'Color', [0.4 0.4 0.4], 'Visible', 'off');
            obj.hCore = [xline(obj.axP, 0, '-', 'Color', [0 0.6 0.3], 'LineWidth', 1, 'Visible', 'off'), ...
                xline(obj.axP, 0, '-', 'Color', [0 0.6 0.3], 'LineWidth', 1, 'Visible', 'off')];
            obj.hBeadMk = plot(obj.axP, NaN, NaN, 'v', 'Color', [0 0.6 0.3], 'MarkerFaceColor', [0 0.6 0.3], 'MarkerSize', 7);
            xlabel(obj.axP, sprintf('%s along the line [\\mum]', axName)); ylabel(obj.axP, 'kcps');
            legend(obj.axP, [obj.hProf obj.hMirr], {'line scan', 'the same line mirrored at the shadow''s centre'}, ...
                'Location', 'southoutside', 'Orientation', 'horizontal', 'AutoUpdate', 'off');
            title(obj.axP, 'line scan', 'FontWeight', 'normal', 'Interpreter', 'none');

            cS = [0 0.7 0.3]; cP = [0.15 0.15 0.15]; cM = [0.35 0.45 0.95]; cG = [0.9 0.45 0.15];
            obj.axB = nexttile(tl, 2); hold(obj.axB, 'on'); grid(obj.axB, 'on');
            obj.hBp = plot(obj.axB, NaN, NaN, '.-', 'Color', cP, 'MarkerSize', 14);
            obj.hBm = plot(obj.axB, NaN, NaN, '.-', 'Color', cM, 'MarkerSize', 14);
            obj.hBg = plot(obj.axB, NaN, NaN, 's', 'Color', cG, 'MarkerFaceColor', cG, 'MarkerSize', 7);
            obj.hBs = plot(obj.axB, NaN, NaN, 'd', 'MarkerSize', 9, 'MarkerFaceColor', cS, 'MarkerEdgeColor', 'k');
            yline(obj.axB, 0, '-', 'Color', [0.6 0.6 0.6]);
            ylabel(obj.axB, sprintf('balance  (+ = %s half brighter)', sideTxt));
            xlabel(obj.axB, 'mirror steps from the plane''s start');
            title(obj.axB, 'this plane', 'FontWeight', 'normal', 'Interpreter', 'none');
            legend(obj.axB, [obj.hBs obj.hBp obj.hBm obj.hBg], {'start', 'steps +', 'steps -', 'to the middle'}, ...
                'Location', 'northeast', 'Orientation', 'horizontal', 'AutoUpdate', 'off');

            obj.axD = nexttile(tl, 4); hold(obj.axD, 'on'); grid(obj.axD, 'on');
            obj.hDp = plot(obj.axD, NaN, NaN, '.-', 'Color', cP, 'MarkerSize', 14);
            obj.hDm = plot(obj.axD, NaN, NaN, '.-', 'Color', cM, 'MarkerSize', 14);
            obj.hDg = plot(obj.axD, NaN, NaN, 's', 'Color', cG, 'MarkerFaceColor', cG, 'MarkerSize', 7);
            obj.hDs = plot(obj.axD, NaN, NaN, 'd', 'MarkerSize', 9, 'MarkerFaceColor', cS, 'MarkerEdgeColor', 'k');
            obj.hDim = yline(obj.axD, 0, '--', 'too dim', 'Color', [0.6 0.1 0.1], 'Visible', 'off', ...
                'LabelHorizontalAlignment', 'left');
            ylabel(obj.axD, 'shadow depth [kcps]');
            xlabel(obj.axD, 'mirror steps from the plane''s start');
            title(obj.axD, 'brightness (only a guard)', 'FontWeight', 'normal');

            obj.hExplain = uicontrol(obj.fig, 'Style', 'text', 'Units', 'normalized', ...
                'Position', [0.01 0.075 0.77 0.2], 'String', '', 'FontSize', 12, ...
                'HorizontalAlignment', 'left', 'BackgroundColor', [1 0.98 0.88]);
            obj.hStop = uicontrol(obj.fig, 'Style', 'pushbutton', 'Units', 'normalized', ...
                'Position', [0.01 0.012 0.2 0.056], 'String', 'STOP (stay here)   [Esc]', ...
                'FontWeight', 'bold', 'FontSize', 11, 'BackgroundColor', [0.85 0.15 0.15], 'ForegroundColor', 'w', ...
                'Callback', @(~, ~) obj.requestStop('now'));
            obj.hFinish = uicontrol(obj.fig, 'Style', 'pushbutton', 'Units', 'normalized', ...
                'Position', [0.22 0.012 0.22 0.056], 'String', 'Finish this plane, then stop', ...
                'FontSize', 11, 'Callback', @(~, ~) obj.requestStop('finish'));
            obj.hPause = uicontrol(obj.fig, 'Style', 'pushbutton', 'Units', 'normalized', ...
                'Position', [0.45 0.012 0.2 0.056], 'String', 'Pause: change laser power', ...
                'FontSize', 11, 'Callback', @(~, ~) obj.togglePause());
            obj.hStatus = uicontrol(obj.fig, 'Style', 'text', 'Units', 'normalized', ...
                'Position', [0.66 0.012 0.33 0.045], 'String', 'running', 'FontSize', 10, ...
                'HorizontalAlignment', 'left', 'BackgroundColor', 'w');
            % the question's answers (shown only while asking)
            cAsk = {[0.2 0.65 0.3], [0.75 0.9 0.75], [0.95 0.95 0.95], [0.95 0.95 0.95]};
            for k = 1:4
                obj.hAsk(k) = uicontrol(obj.fig, 'Style', 'pushbutton', 'Units', 'normalized', ...
                    'Position', [0.79 0.228 - 0.051 * (k - 1) 0.19 0.045], 'String', '', 'FontSize', 11, ...
                    'BackgroundColor', cAsk{k}, 'Visible', 'off', 'Callback', @(~, ~) obj.setAnswer(k));
            end
            set(obj.hAsk(1), 'ForegroundColor', 'w', 'FontWeight', 'bold');
            drawnow;
        end

        function k = ask(obj, question, choices)
            % show the question in the status line and up to 3 answer
            % buttons; wait for a click. k = the answer's number, 0 = the
            % window was closed or STOP was pressed.
            obj.answer = 0;
            if ~obj.isOpen(), k = 0; return; end
            for j = 1:numel(obj.hAsk)
                if j <= numel(choices)
                    set(obj.hAsk(j), 'String', choices{j}, 'Visible', 'on', 'Enable', 'on');
                else
                    set(obj.hAsk(j), 'Visible', 'off');
                end
            end
            obj.setStatus(question);
            figure(obj.fig);
            beep;
            while obj.isOpen() && obj.answer == 0 && ~strcmp(obj.stopRequested, 'now')
                pause(0.1);
            end
            if obj.isOpen(), set(obj.hAsk, 'Visible', 'off'); obj.setStatus('running'); end
            k = obj.answer;
        end

        function setAnswer(obj, k)
            obj.answer = k;
        end

        function togglePause(obj)
            % Pause: the run stops after the current line (mirrors stay) so
            % the laser power can be changed by hand; pressed again (Continue)
            % it goes on. Pressed again before the pause began: cancelled.
            obj.pauseRequested = ~obj.pauseRequested;
            if ~obj.isOpen(), return; end
            if obj.pauseRequested && ~obj.paused
                set(obj.hPause, 'String', 'Pausing after this line... (press again: cancel)');
            elseif ~obj.pauseRequested && ~obj.paused
                set(obj.hPause, 'String', 'Pause: change laser power');
            end
            drawnow;
        end

        function setMeasure(obj, what, xLabelText)
            % what the balance is taken from, and the x axis of the right panels
            obj.coreMode = contains(what, 'bead');
            obj.arrowLine = contains(what, 'ARROW on the line');
            if ~obj.isOpen(), return; end
            if obj.arrowLine
                title(obj.axB, what, 'FontWeight', 'normal', 'Interpreter', 'none');
                ylabel(obj.axB, 'arrow [\mum] (rings)  /  inside balance');
            else
                title(obj.axB, sprintf('balance of %s', what), 'FontWeight', 'normal', 'Interpreter', 'none');
            end
            xlabel(obj.axB, xLabelText); xlabel(obj.axD, xLabelText);
            if obj.coreMode
                legend(obj.axP, [obj.hProf obj.hMirr obj.hCore(1)], {'line scan', 'mirrored at the middle of the shadow', ...
                    'the bead''s part compared'}, 'Location', 'southoutside', 'Orientation', 'horizontal', 'AutoUpdate', 'off');
            end
        end

        function setDimLevel(obj, level)
            % the "too dim" line (after a laser power change)
            if ~obj.isOpen() || ~isfinite(level), return; end
            obj.hDim.Value = level; obj.hDim.Visible = 'on';
            drawnow limitrate;
        end

        function waitPause(obj, msg)
            % called by the routine at a safe point: wait for Continue (or STOP)
            obj.paused = true;
            if obj.isOpen()
                set(obj.hPause, 'String', 'Continue (the power is set)', 'BackgroundColor', [0.2 0.65 0.3], ...
                    'ForegroundColor', 'w', 'FontWeight', 'bold');
                obj.setStatus(msg);
                figure(obj.fig);
                beep;
            end
            while obj.isOpen() && obj.pauseRequested && ~strcmp(obj.stopRequested, 'now')
                pause(0.1);
            end
            obj.pauseRequested = false;
            obj.paused = false;
            if obj.isOpen()
                set(obj.hPause, 'String', 'Pause: change laser power', 'BackgroundColor', [0.94 0.94 0.94], ...
                    'ForegroundColor', 'k', 'FontWeight', 'normal');
                obj.setStatus('running');
            end
        end

        function setAxis(obj, axName)
            % the labels for lines along x or along y
            if ~obj.isOpen(), return; end
            if strcmp(axName, 'x'), sideTxt = 'left'; else, sideTxt = 'lower'; end
            xlabel(obj.axP, sprintf('%s along the line [\\mum]', axName));
            if obj.arrowLine
                if strcmp(axName, 'x'), bTxt = 'right'; else, bTxt = 'upper'; end
                ylabel(obj.axB, sprintf('arrow [\\mum] (+ = %s) / inside', bTxt));
            else
                ylabel(obj.axB, sprintf('balance  (+ = %s half brighter)', sideTxt));
            end
        end

        function tf = isOpen(obj)
            tf = ~isempty(obj.fig) && isvalid(obj.fig);
        end

        function showXY(obj, img, xv, yv, c, r, lineX, lineY, label)
            % the plane's xy scan, the middle c = [x y], the circle (radius
            % r) and the line that will be scanned
            if ~obj.isOpen(), return; end
            if ~isempty(obj.hBead) && isvalid(obj.hBead)
                set(obj.hBead, 'XData', NaN, 'YData', NaN); set(obj.hArrow, 'Visible', 'off');
            end
            set(obj.hImg, 'CData', img, 'XData', xv, 'YData', yv);
            set(obj.axXY, 'XLim', [min(xv) max(xv)], 'YLim', [min(yv) max(yv)]);
            if isempty(obj.hCbar), obj.hCbar = colorbar(obj.axXY); ylabel(obj.hCbar, 'kcps'); end
            if all(isfinite(c))
                set(obj.hMid, 'XData', c(1), 'YData', c(2));
                t = linspace(0, 2 * pi, 80);
                if isfinite(r), set(obj.hCirc, 'XData', c(1) + r * cos(t), 'YData', c(2) + r * sin(t)); end
            else
                set([obj.hMid obj.hCirc], 'XData', NaN, 'YData', NaN);
            end
            set(obj.hLine, 'XData', lineX, 'YData', lineY);
            title(obj.axXY, label, 'FontWeight', 'normal', 'Interpreter', 'none');
            drawnow limitrate;
        end

        function planeStart(obj, name, edge, dimLevel)
            if ~obj.isOpen(), return; end
            set([obj.hBs obj.hBp obj.hBm obj.hBg obj.hDs obj.hDp obj.hDm obj.hDg], 'XData', NaN, 'YData', NaN);
            if ~isempty(obj.hRing) && isvalid(obj.hRing), set(obj.hRing, 'XData', NaN, 'YData', NaN); end
            delete(obj.hEdge(isvalid(obj.hEdge))); delete(obj.hMarks(isvalid(obj.hMarks)));
            obj.hEdge = gobjects(0); obj.hMarks = gobjects(0);
            if isfinite(edge)
                obj.hEdge(1) = yline(obj.axB, edge, '--', 'edge', 'Color', [0.5 0.5 0.5], 'LabelHorizontalAlignment', 'left');
                obj.hEdge(2) = yline(obj.axB, -edge, '--', 'edge', 'Color', [0.5 0.5 0.5], 'LabelHorizontalAlignment', 'left');
            end
            if isfinite(dimLevel), obj.hDim.Value = dimLevel; obj.hDim.Visible = 'on'; else, obj.hDim.Visible = 'off'; end
            title(obj.axB, name, 'FontWeight', 'normal', 'Interpreter', 'none');
            set([obj.hProf obj.hMirr], 'XData', NaN, 'YData', NaN);
            drawnow limitrate;
        end

        function showLine(obj, pos, p, q, label)
            % the latest line and the same line mirrored at the shadow's centre
            if ~obj.isOpen(), return; end
            set(obj.hProf, 'XData', pos, 'YData', p);
            useCore = ~isempty(q) && isfield(q, 'coreRange') && all(isfinite(q.coreRange)) && obj.coreMode;
            if useCore, cF = q.coreC;
            elseif ~isempty(q) && isfield(q, 'foldAt') && isfinite(q.foldAt), cF = q.foldAt;
            elseif ~isempty(q), cF = q.xc; else, cF = NaN; end
            if isfinite(cF)
                set(obj.hMirr, 'XData', 2 * cF - pos, 'YData', p);
                obj.hXc.Value = cF; obj.hXc.Visible = 'on';
            else
                set(obj.hMirr, 'XData', NaN, 'YData', NaN); obj.hXc.Visible = 'off';
            end
            if useCore
                obj.hCore(1).Value = q.coreRange(1); obj.hCore(2).Value = q.coreRange(2);
                set(obj.hCore, 'Visible', 'on');
            else
                set(obj.hCore, 'Visible', 'off');
            end
            if obj.arrowLine && ~isempty(q) && isfield(q, 'arrowSeen') && q.arrowSeen
                set(obj.hBeadMk, 'XData', q.beadPos, 'YData', interp1(pos, p, q.beadPos));   % the bead (the arrow's tip)
            elseif ~isempty(q) && isfield(q, 'bead') && q.bead && all(isfinite(q.beadX))
                set(obj.hBeadMk, 'XData', q.beadX, 'YData', interp1(pos, p, q.beadX));   % the bead's deeps and bump
            else
                set(obj.hBeadMk, 'XData', NaN, 'YData', NaN);
            end
            set(obj.axP, 'XLim', [min(pos) max(pos)]);
            title(obj.axP, label, 'FontWeight', 'normal', 'Interpreter', 'none');
            drawnow limitrate;
        end

        function points(obj, n, b, depth, kind)
            % the plane's lines (or fine scans) in the order they were taken:
            % position n (steps or urad from the plane's start, or the scan's
            % number), balance (or arrow length) b, depth (or surface level),
            % kind 0 start / 1 steps + / 2 steps - / 3 to the chosen place.
            % Each move is drawn from the scan before it to its own scan, in
            % the colour of its direction - the path back and forth.
            if ~obj.isOpen(), return; end
            n = n(:); b = b(:); depth = depth(:); kind = kind(:);
            hb = {obj.hBs, obj.hBp, obj.hBm, obj.hBg}; hd = {obj.hDs, obj.hDp, obj.hDm, obj.hDg};
            set(obj.hBs, 'XData', n(kind == 0), 'YData', b(kind == 0));
            set(obj.hDs, 'XData', n(kind == 0), 'YData', depth(kind == 0));
            for k = 1:3
                j = find(kind == k);
                j = j(j > 1);
                xs = reshape([n(j - 1) n(j) NaN(numel(j), 1)]', [], 1);
                ys = reshape([b(j - 1) b(j) NaN(numel(j), 1)]', [], 1);
                ds = reshape([depth(j - 1) depth(j) NaN(numel(j), 1)]', [], 1);
                mi = 2:3:numel(xs);          % a marker on each move's own scan only
                if isempty(mi), xs = NaN; ys = NaN; ds = NaN; mi = 1; end
                set(hb{k + 1}, 'XData', xs, 'YData', ys, 'MarkerIndices', mi);
                set(hd{k + 1}, 'XData', xs, 'YData', ds, 'MarkerIndices', mi);
            end
            if any(isfinite(n))
                lim = [min(n) max(n)] + [-1 1] * max(5, 0.06 * (max(n) - min(n)));
                set([obj.axB obj.axD], 'XLim', lim);
            end
            drawnow limitrate;
        end

        function markModes(obj, x, b, mode)
            % green rings: the lines that used the bead's balance (its bump was seen)
            if ~obj.isOpen(), return; end
            s = mode(:) == 2;
            x = x(:); b = b(:);
            if isempty(obj.hRing) || ~isvalid(obj.hRing)
                obj.hRing = plot(obj.axB, NaN, NaN, 'o', 'Color', [0 0.6 0.3], 'MarkerSize', 11, 'LineWidth', 1.2);
            end
            set(obj.hRing, 'XData', x(s), 'YData', b(s));
            drawnow limitrate;
        end

        function marks(obj, edges, middle, target)
            % edges and middle (steps from the plane's start, on the - pass),
            % the balance the mirror is steered to
            if ~obj.isOpen(), return; end
            cA = [0.85 0.33 0.1];
            ee = edges(:)';
            for e = ee(isfinite(ee))
                obj.hMarks(end + 1) = xline(obj.axB, e, ':', 'Color', cA, 'LineWidth', 1.2);
            end
            if isfinite(middle)
                obj.hMarks(end + 1) = xline(obj.axB, middle, '-', 'middle', 'Color', cA, 'LineWidth', 1.5, ...
                    'LabelVerticalAlignment', 'bottom');
            end
            if isfinite(target)
                obj.hMarks(end + 1) = yline(obj.axB, target, '-', 'target', 'Color', cA, 'LineWidth', 1, ...
                    'LabelHorizontalAlignment', 'right');
            end
            drawnow;
        end

        function explain(obj, lines)
            if ischar(lines), lines = {lines}; end
            obj.explanation = lines;
            if ~isempty(lines)
                obj.explainLog{end + 1} = strjoin(lines, ' / ');
                if numel(obj.explainLog) > 5000, obj.explainLog(1:1000) = []; end
            end
            if obj.isOpen(), set(obj.hExplain, 'String', lines); drawnow limitrate; end
        end

        function setStatus(obj, s)
            if obj.isOpen(), set(obj.hStatus, 'String', s); end
        end

        function requestStop(obj, kind)
            % 'now' (stop, stay) or 'finish' (finish this plane). 'now' wins.
            if strcmp(obj.stopRequested, 'now'), return; end
            obj.stopRequested = kind;
            if strcmp(kind, 'now')
                obj.setStatus('STOPPING: the scan stops, mirrors stay where they are');
                if ~isempty(obj.onStop), try, obj.onStop(); catch, end, end
            else
                obj.setStatus('FINISHING: this plane goes to its middle, then it stops');
            end
            if obj.isOpen()
                set(obj.hFinish, 'Enable', 'off');
                if strcmp(kind, 'now'), set(obj.hStop, 'Enable', 'off'); end
            end
            drawnow;
        end

        function done(obj, s)
            obj.setStatus(s);
            if obj.isOpen()
                set([obj.hStop obj.hFinish obj.hPause], 'Enable', 'off');
                set(obj.fig, 'CloseRequestFcn', 'closereq', 'WindowKeyPressFcn', '');
            end
        end

        % ---------------- the arrow (alignStedLine, assess 'arrow' / 'auto' / 'ask') ----------------
        function showArrow(obj, img, xv, yv, q, label)
            % a fine xy scan: the circle fitted to the shadow's edge, its
            % middle, the bead and the arrow from the middle to the bead
            if ~obj.isOpen(), return; end
            set(obj.hImg, 'CData', img, 'XData', xv, 'YData', yv);
            set(obj.axXY, 'XLim', [min(xv) max(xv)], 'YLim', [min(yv) max(yv)]);
            if isempty(obj.hCbar), obj.hCbar = colorbar(obj.axXY); ylabel(obj.hCbar, 'kcps'); end
            obj.ensureArrowHandles();
            set(obj.hLine, 'XData', NaN, 'YData', NaN);
            t = linspace(0, 2 * pi, 80);
            if ~isempty(q) && ~q.lost
                set(obj.hMid, 'XData', q.c(1), 'YData', q.c(2));
                set(obj.hCirc, 'XData', q.c(1) + q.r * cos(t), 'YData', q.c(2) + q.r * sin(t));
            else
                set([obj.hMid obj.hCirc], 'XData', NaN, 'YData', NaN);
            end
            if ~isempty(q) && ~q.lost && all(isfinite(q.bead))
                if q.beadSeen, col = 'k'; else, col = 'm'; end
                set(obj.hBead, 'XData', q.bead(1), 'YData', q.bead(2), 'Color', col);
                if q.beadSeen
                    set(obj.hArrow, 'XData', q.c(1), 'YData', q.c(2), 'UData', q.arrow(1), 'VData', q.arrow(2), 'Visible', 'on');
                else
                    set(obj.hArrow, 'Visible', 'off');
                end
            else
                set(obj.hBead, 'XData', NaN, 'YData', NaN); set(obj.hArrow, 'Visible', 'off');
            end
            title(obj.axXY, label, 'FontWeight', 'normal', 'Interpreter', 'none');
            drawnow limitrate;
        end

        function arrowMode(obj, name, tol, floorLevel)
            % the panels for an arrow plane: the arrow's path (x, y), its
            % length scan by scan (tol = "very close"), the surface level
            % (floorLevel = too dim)
            if ~obj.isOpen(), return; end
            obj.ensureArrowHandles();
            obj.planeStart(name, NaN, floorLevel);
            set(obj.hDim, 'Label', 'too dim');
            obj.hMarks(end + 1) = yline(obj.axB, tol, ':', 'very close', 'Color', [0 0.6 0.3], ...
                'LabelHorizontalAlignment', 'left');
            ylabel(obj.axB, 'arrow length [\mum]'); xlabel(obj.axB, 'fine xy scan in this plane');
            legend(obj.axB, [obj.hBs obj.hBp obj.hBm obj.hBg], {'start', 'probe', 'toward (0, 0)', 'to the chosen place'}, ...
                'Location', 'northeast', 'Orientation', 'horizontal', 'AutoUpdate', 'off');
            ylabel(obj.axD, 'surface level [kcps]'); xlabel(obj.axD, 'fine xy scan in this plane');
            title(obj.axD, 'brightness (only a guard)', 'FontWeight', 'normal');
            set(obj.hCore, 'Visible', 'off'); obj.hXc.Visible = 'off';
            set([obj.hProf obj.hMirr obj.hBeadMk], 'XData', NaN, 'YData', NaN);
            t = linspace(0, 2 * pi, 80);
            set(obj.hTolC, 'XData', tol * cos(t), 'YData', tol * sin(t), 'Visible', 'on');
            set(obj.hPath, 'XData', NaN, 'YData', NaN, 'Visible', 'on');
            set(obj.hPathEnd, 'XData', NaN, 'YData', NaN, 'Visible', 'on');
            set(obj.hPathStart, 'XData', NaN, 'YData', NaN, 'Visible', 'on'); set(obj.hOrigin, 'Visible', 'on');
            xlabel(obj.axP, 'arrow x [\mum]  (bead - middle)'); ylabel(obj.axP, 'arrow y [\mum]');
            legend(obj.axP, [obj.hPathStart obj.hPath obj.hTolC], {'start', 'after each move', 'very close'}, ...
                'Location', 'southoutside', 'Orientation', 'horizontal', 'AutoUpdate', 'off');
            title(obj.axP, 'the arrow, scan by scan: aligned = at the middle (0, 0)', 'FontWeight', 'normal');
            drawnow limitrate;
        end

        function arrowPath(obj, v)
            % v: [x y] arrows of the plane's fine scans, in order
            if ~obj.isOpen() || isempty(v), return; end
            set(obj.hPathStart, 'XData', v(1, 1), 'YData', v(1, 2));
            set(obj.hPath, 'XData', v(:, 1), 'YData', v(:, 2));
            set(obj.hPathEnd, 'XData', v(end, 1), 'YData', v(end, 2));
            L = max([0.1; abs(v(:))]) * 1.15;
            set(obj.axP, 'XLim', [-L L], 'YLim', [-L L], 'DataAspectRatio', [1 1 1]);
            drawnow limitrate;
        end

        function lineMode(obj, axName, what, xLabelText)
            % back to the panels of a line plane
            if ~obj.isOpen(), return; end
            if ~isempty(obj.hPath) && isvalid(obj.hPath)
                set([obj.hPath obj.hPathEnd obj.hPathStart obj.hTolC obj.hOrigin], 'Visible', 'off');
                set([obj.hBead], 'XData', NaN, 'YData', NaN); set(obj.hArrow, 'Visible', 'off');
            end
            set(obj.axP, 'XLimMode', 'auto', 'YLimMode', 'auto', 'DataAspectRatioMode', 'auto');
            ylabel(obj.axP, 'kcps');
            legend(obj.axP, [obj.hProf obj.hMirr], {'line scan', 'the same line mirrored at the shadow''s centre'}, ...
                'Location', 'southoutside', 'Orientation', 'horizontal', 'AutoUpdate', 'off');
            title(obj.axD, 'brightness (only a guard)', 'FontWeight', 'normal');
            ylabel(obj.axD, 'shadow depth [kcps]');
            set(obj.hDim, 'Label', 'too dim');
            legend(obj.axB, [obj.hBs obj.hBp obj.hBm obj.hBg], {'start', 'steps +', 'steps -', 'to the middle'}, ...
                'Location', 'northeast', 'Orientation', 'horizontal', 'AutoUpdate', 'off');
            obj.setAxis(axName);
            obj.setMeasure(what, xLabelText);
        end

        function snapshot(obj, file)
            % print keeps the axes inside the panel (exportgraphics drops them)
            if obj.isOpen(), print(obj.fig, file, '-dpng', '-r90'); end
        end
    end

    properties (Access = private)
        hExplain; hStop; hFinish; hStatus; hPause; hAsk = gobjects(1, 4)
    end

    properties (SetAccess = private)
        answer = 0      % the last answer (button number), 0 = none yet
        pauseRequested = false  % Pause pressed (cleared by Continue)
        paused = false          % the routine is waiting (for Continue)
        coreMode = false        % the balance is the bead's (inside the shadow)
        arrowLine = false       % the arrow on the line (the bead - the middle, um)
    end

    properties (Access = private)
        hBead = []; hArrow = []; hPath = []; hPathEnd = []; hPathStart = []; hTolC = []; hOrigin = []
    end

    methods (Access = private)
        function ensureArrowHandles(obj)
            if ~isempty(obj.hBead) && isvalid(obj.hBead), return; end
            obj.hBead = plot(obj.axXY, NaN, NaN, 'kx', 'MarkerSize', 14, 'LineWidth', 2.5);
            obj.hArrow = quiver(obj.axXY, 0, 0, 0, 0, 0, 'k', 'LineWidth', 2, 'MaxHeadSize', 0.6, 'Visible', 'off');
            obj.hTolC = plot(obj.axP, NaN, NaN, ':', 'Color', [0 0.6 0.3], 'LineWidth', 1.2, 'Visible', 'off');
            obj.hPath = plot(obj.axP, NaN, NaN, '.-', 'Color', [0.2 0.45 0.8], 'MarkerSize', 14, 'LineWidth', 1.2, ...
                'Visible', 'off');
            obj.hPathStart = plot(obj.axP, NaN, NaN, 'd', 'MarkerSize', 9, 'MarkerFaceColor', [0 0.7 0.3], ...
                'MarkerEdgeColor', 'k', 'Visible', 'off');
            obj.hPathEnd = plot(obj.axP, NaN, NaN, 'o', 'MarkerSize', 11, 'Color', [0.85 0.33 0.1], 'LineWidth', 1.5, ...
                'Visible', 'off');
            obj.hOrigin = plot(obj.axP, 0, 0, 'k+', 'MarkerSize', 12, 'LineWidth', 1.2, 'Visible', 'off');
        end

        function onKey(obj, e)
            if strcmp(e.Key, 'escape'), obj.requestStop('now'); end
        end

        function onClose(obj, f)
            obj.requestStop('now');      % closing the window = stop
            delete(f);
        end
    end
end
