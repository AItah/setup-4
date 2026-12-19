function testNewStripScanGraphics()
% Classic result GUI only, fake motion only. No real stage adapter is used.
    cases = {[1 0 0], [2 0 1], [2 3 1]}; % X, ZX, ZXY: exercise nonstandard axes too.
    views = {};
    cleanup = onCleanup(@closeResultWindows); %#ok<NASGU>
    selected = [];
    for n = 1:3
        config = struct('Centre', [10.5 20.5 30.5], 'Order', cases{n}, ...
            'Vectors', {{[9 10 11 12], [19 20 21 22], [30 31]}}, ...
            'IntegrationMs', 10, 'SettleMs', 0, 'BackAndForth', true, 'ReturnToCentre', false);
        for a = find(config.Order == 0); config.Vectors{a} = config.Centre(a); end
        plan = NewStripScanPlan.build(config);
        view = NewStripScanResult(plan, @setRegion, 'off');
        views{end+1} = view;
        fake = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan, fake.interface(), @(~,xyz,~) sum(xyz));
        run.start(false); view.attach(run);
        assert(all(isnan(view.Data(:))));
        assert(~isempty(view.Figure.WindowButtonMotionFcn) && ~isempty(view.Figure.WindowButtonDownFcn));
        image = findobj(view.Axes, 'Type', 'image');
        if n > 1; assert(all(image.AlphaData(:) == 0)); end
        [xyz, sub, index] = NewStripScanPlan.point(plan, 1);
        xy = xyz(plan.Axes(1));
        if n > 1; xy(2) = xyz(plan.Axes(2)); end
        [text, near, value] = view.inspectPoint(xy);
        assert(isequal(near, xyz) && isnan(value) && ~isempty(strfind(text,'unmeasured'))); %#ok<STREMP>
        for tick = 1:4; run.advance(); end
        assert(run.Measured == 1);
        view.sync(run);
        [text, near, value] = view.inspectPoint(xy);
        assert(isequal(near, xyz) && value == sum(xyz) && ~isempty(strfind(text,'SIMULATED'))); %#ok<STREMP>
        view.pinPoint(xy);
        saved = getappdata(view.Figure, 'ScanData');
        assert(saved.Intensity(index) == sum(xyz) && saved.Measured == 1);
        if n > 1
            assert(nnz(image.AlphaData) == 1);
            assert(image.CData(sub(1),sub(2)) == sum(xyz));
            assert(strcmp(view.Axes.YDir,'normal'));
        else
            line = findobj(view.Axes, 'Type', 'line', 'Marker','o');
            assert(nnz(isfinite(line.YData)) == 1);
        end

        colors = findobj(view.Figure, 'Type','uipanel','Title','Colormap');
        auto = findobj(colors, 'Style','checkbox');
        map = findobj(colors, 'Style','popupmenu');
        map.Value = 4; map.Callback(map,[]);
        assert(isequal(colormap(view.Axes), hot(size(colormap(view.Axes),1))));
        edits = findobj(colors, 'Style','edit','Enable','on');
        % Locate the min/max by their horizontal position, independent of handle order.
        [~, order] = sort(arrayfun(@(h) h.Position(1), edits));
        edits = edits(order);
        auto.Value = 0;
        edits(1).String = '10'; edits(2).String = '100'; edits(1).Callback(edits(1),[]);
        assert(isequal(caxis(view.Axes),[10 100]));
        edits(1).String = '200'; edits(1).Callback(edits(1),[]);
        assert(isequal(caxis(view.Axes),[10 100])); % invalid scale keeps previous usable scale
        auto.Value = 1; auto.Callback(auto,[]);
        bounds = [plan.Vectors{plan.Axes(1)}([1 end]); 0 1];
        if n > 1; bounds(2,:) = plan.Vectors{plan.Axes(2)}([1 end]); end
        view.applyBounds(bounds);
        assert(isequal(selected.Order, plan.Order) && isequal(run.Plan, plan));
        run.stop(); view.sync(run);
        assert(isgraphics(view.Figure) && nnz(isfinite(view.Data)) == 1);
        if n == 3
            slider = findobj(view.Figure, 'Style','slider');
            slider.Value = 2; view.selectLayer();
            assert(view.Layer == 2 && all(image.AlphaData(:) == 0));
            slider.Value = 1; view.selectLayer();
            assert(view.Layer == 1 && nnz(image.AlphaData) == 1);
        end
    end
    assert(numel(findall(groot, 'Tag','NV_LAB_newStripScanResult')) == 3);
    assert(all(cellfun(@(v) nnz(isfinite(v.Data)) == 1, views)));
    % Closing an active result must stop its run and dispose its UI timer.
    view = NewStripScanResult(views{1}.Plan, @setRegion, 'off');
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(view.Plan, fake.interface(), @(~,~,~) 2);
    run.start(false); view.attach(run);
    window = view.Figure;
    view.close();
    assert(~run.Running && strcmp(run.Status,'Stopped') && fake.EndCount == 1 && ~isgraphics(window));
    drawnow;
    remainingTimers = timerfindall('Name','NV_LAB_newStripScanCrosshair');
    % Older MATLAB timer arrays wrap Java objects and overload length/size,
    % but not numel. Count the logical timer array, not its scalar wrapper.
    assert(length(remainingTimers) == 3, sprintf('Expected 3 surviving result timers, found %d.', length(remainingTimers)));
    % Two detector channels retain separate kcps/counts and a NaN-safe Sum
    % view in every supported dimensionality, without changing coordinates.
    for n = 1:3
        config = views{n}.Plan;
        config.Acquisition = 'Naive (direct)'; config.Laser = 'Green'; config.Detector = 'Both';
        plan = NewStripScanPlan.build(config);
        view = NewStripScanResult(plan, @setRegion, 'off');
        fake = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan, fake.interface(), @fakeRealMeasurement);
        run.start(false); view.attach(run);
        for tick = 1:4; run.advance(); end
        view.sync(run);
        [xyz,sub] = NewStripScanPlan.point(plan,1);
        xy = xyz(plan.Axes(1));
        if n > 1; xy(2) = xyz(plan.Axes(2)); end
        for channel = 1:3
            view.selectChannel(channel);
            [text,near,value] = view.inspectPoint(xy);
            assert(isequal(xyz,near) && value == channel*2 && ~isempty(strfind(text,'kcps')));
            view.pinPoint(xy);
            image = findobj(view.Axes,'Type','image');
            if n > 1; assert(nnz(image.AlphaData) == 1 && image.CData(sub(1),sub(2)) == channel*2); end
        end
        saved = getappdata(view.Figure,'ScanData');
        assert(saved.Counts(1) == 20 && saved.Counts(plan.TotalPoints+1) == 40);
        assert(saved.IntegrationMs(1) == 10 && saved.Windows(1) == 200);
        assert(all(isnan(saved.Intensity(2:plan.TotalPoints))));
        view.close();
        assert(strcmp(run.Status,'Stopped') && fake.EndCount == 1);
    end
    % Strip-boundary refreshes must not make hover/pins read stale scan data. Final
    % synchronization always retains the complete data/timing snapshot.
    view = NewStripScanResult(views{1}.Plan,@setRegion,'off');
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(view.Plan,fake.interface(),@(~,~,~) 17);
    run.start(false); view.attach(run); run.advance(true);
    view.sync(run,true);
    xyz = NewStripScanPlan.point(view.Plan,1);
    [~,~,value] = view.inspectPoint(xyz(view.Plan.Axes(1)));
    assert(value == 17);
    run.stop(); view.sync(run,true);
    saved = getappdata(view.Figure,'ScanData');
    assert(saved.Measured == 1 && saved.Timing.Points == 1 && saved.Intensity(1) == 17);
    view.close();
    % Scaling stays global across layers, with a true per-point Sum range.
    % Unchanged palettes/data must not write graphics properties again.
    config = views{3}.Plan; config.Detector = 'Both';
    config.Vectors = {[10 11],[20 21],[30 31]};
    plan = NewStripScanPlan.build(config);
    samples = [3 10;-2 30;7 1;0 15;100 -20;-50 2;4 60;6 9];
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,fake.interface(),@(~,~,c) samples(c.PointNumber,:));
    view = NewStripScanResult(plan,@setRegion,'off');
    run.start(false); view.attach(run);
    originalMap = colormap(view.Axes); imageWrites = 0;
    image = findobj(view.Axes,'Type','image');
    imageListener = addlistener(image,'CData','PostSet',@imageChanged);
    for point = 1:plan.TotalPoints; run.advance(true); view.sync(run); end
    assert(strcmp(run.Status,'Completed'),run.Message);
    assert(isequal(run.IntensityRange,[-50 100;-20 60;-48 80]));
    assert(isequal(colormap(view.Axes),originalMap));
    before = imageWrites; view.sync(run);
    assert(imageWrites == before,'An unchanged image was rewritten during status-only synchronization.');
    slider = findobj(view.Figure,'Style','slider');
    for layer = 1:2
        slider.Value = layer; view.selectLayer();
        for channel = 1:3
            view.selectChannel(channel);
            expected = run.Data(:,:,layer,1);
            if channel == 2; expected = run.Data(:,:,layer,2); end
            if channel == 3; expected = sum(run.Data(:,:,layer,:),4); end
            assert(isequal(image.CData,expected) && all(image.AlphaData(:) == 1));
            assert(isequal(view.Axes.CLim,run.IntensityRange(channel,:)));
            for point = 1:plan.TotalPoints
                [xyz,sub] = NewStripScanPlan.point(plan,point);
                if sub(3) ~= layer; continue; end
                [~,~,value] = view.inspectPoint(xyz(plan.Axes(1:2)));
                assert(value == expected(sub(1),sub(2)));
            end
        end
    end
    assert(isequal(colormap(view.Axes),originalMap));
    delete(imageListener); view.close();
    % The actual result Stop Scan button requests normal stop-and-return;
    % closing the result afterwards must not schedule another move.
    plan = views{1}.Plan;
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,fake.interface(),@(~,~,~) 3);
    view = NewStripScanResult(plan,@setRegion,'off');
    run.start(false); view.attach(run); run.advance(true);
    button = findobj(view.Figure,'Style','pushbutton','String','Stop Scan');
    button.Callback(button,[]); view.sync(run);
    saved = getappdata(view.Figure,'ScanData');
    assert(strcmp(run.Status,'Stopped') && isequal(fake.Position,run.StartPosition));
    assert(fake.StopCount == 0 && fake.CancelCount == 1 && saved.Measured == 1);
    assert(isequal(saved.StartPosition,run.StartPosition));
    before = size(fake.Targets,1); view.close();
    assert(size(fake.Targets,1) == before && fake.EndCount == 1);
    % Drive the actual automatic callback after EVERY phase/point. Only a
    % completed strip writes plot data; hover stays live before that boundary.
    for n = 1:3
        plan = views{n}.Plan;
        fake = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan,fake.interface(),@(~,~,~) 23);
        view = NewStripScanResult(plan,@setRegion,'off');
        run.start(false); view.attach(run);
        run.Updated = @(r) view.sync(r,true);
        imageWrites = 0;
        plot = findobj(view.Axes,'Type','image'); property = 'CData';
        if n == 1; plot = findobj(view.Axes,'Type','line','Marker','o'); property = 'YData'; end
        listener = addlistener(plot,property,'PostSet',@imageChanged);
        for point = 1:plan.TotalPoints
            run.advance(true);
            saved = getappdata(view.Figure,'ScanData');
            expected = floor(point/plan.Counts(1))*plan.Counts(1);
            assert(saved.Measured == expected);
            assert(nnz(isfinite(view.Data)) == expected);
            if point == 1
                xyz = NewStripScanPlan.point(plan,1);
                [~,~,value] = view.inspectPoint(xyz(plan.Axes(1:min(2,n))));
                assert(value == 23 && saved.Measured == 0);
            end
        end
        assert(imageWrites == plan.TotalPoints/plan.Counts(1),'Plot data was rewritten between strip boundaries.');
        delete(listener); view.close();
    end
    % Stop/error mid-strip must force the partial data into the actual plot.
    for failed = [false true]
        plan = views{2}.Plan;
        fake = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan,fake.interface(),@(~,~,~) 29);
        view = NewStripScanResult(plan,@setRegion,'off');
        run.start(false); view.attach(run); run.Updated = @(r) view.sync(r,true);
        run.advance(true);
        saved = getappdata(view.Figure,'ScanData'); assert(saved.Measured == 0);
        if failed
            fake.FailMoveAt = 2; run.advance(true);
            assert(strcmp(run.Status,'Failed'));
        else
            run.stop(true); assert(strcmp(run.Status,'Stopped'));
        end
        saved = getappdata(view.Figure,'ScanData');
        plot = findobj(view.Axes,'Type','image');
        assert(saved.Measured == 1 && saved.Intensity(1) == 29 && nnz(plot.AlphaData) == 1);
        view.close();
    end
    % Crosshair timers must not repaint the active or previous result windows
    % during a scan. Strip/final refreshes still update the active position;
    % ordinary idle polling resumes afterwards. No controller IO is involved.
    hadPosition = isappdata(groot,'NV_LAB_newStripScanPosition');
    oldPosition = getappdata(groot,'NV_LAB_newStripScanPosition');
    hadLease = isappdata(groot,'NV_LAB_newStripScanLease');
    oldLease = getappdata(groot,'NV_LAB_newStripScanLease');
    restore = onCleanup(@() restoreCrosshairState(hadPosition,oldPosition,hadLease,oldLease));
    setappdata(groot,'NV_LAB_newStripScanPosition',struct('Position',[9 20 30],'Time',now));
    setappdata(groot,'NV_LAB_newStripScanLease','fake crosshair scan lease');
    plan = views{2}.Plan;
    previous = NewStripScanResult(plan,@setRegion,'off'); previousData = previous.Data;
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,fake.interface(),@(~,~,~) 31);
    view = NewStripScanResult(plan,@setRegion,'off');
    run.start(false); view.attach(run); run.Updated = @(r) view.sync(r,true);
    activeLabel = stagePositionLabel(view.Figure);
    oldLabel = stagePositionLabel(previous.Figure);
    activeBefore = activeLabel.String; previousBefore = oldLabel.String;
    setappdata(groot,'NV_LAB_newStripScanPosition',struct('Position',[10 20 31],'Time',now));
    tickCrosshairTimers();
    assert(strcmp(activeLabel.String,activeBefore) && strcmp(oldLabel.String,previousBefore));
    for point = 1:plan.Counts(1); run.advance(true); end
    assert(~strcmp(activeLabel.String,activeBefore) && strcmp(oldLabel.String,previousBefore));
    activeBefore = activeLabel.String;
    setappdata(groot,'NV_LAB_newStripScanPosition',struct('Position',[11 20 30],'Time',now));
    tickCrosshairTimers();
    assert(strcmp(activeLabel.String,activeBefore) && strcmp(oldLabel.String,previousBefore));
    % The active run alone also inhibits its timer, even with an injected
    % motion adapter that does not reserve the global hardware lease.
    rmappdata(groot,'NV_LAB_newStripScanLease');
    tickCrosshairTimers();
    assert(strcmp(activeLabel.String,activeBefore) && ~strcmp(oldLabel.String,previousBefore));
    run.stop();
    assert(~strcmp(activeLabel.String,activeBefore)); % Stop forces the latest position immediately.
    assert(isequaln(previous.Data,previousData));
    view.close(); previous.close(); clear restore
    root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
    output = fullfile(root, '.local', 'new-strip-scan');
    if exist(output, 'dir')
        print(views{2}.Figure, fullfile(output, 'result-preview.png'), '-dpng', '-r110');
    end
    fprintf('PASS: 1D/2D/3D result windows, independent data, NaN transparency, hover/marker mapping, region setup, layers and colour controls.\n');
    function setRegion(next)
        selected = next;
    end
    function value = fakeRealMeasurement(~,~,~)
        value = struct('Counts',[20 40], 'IntegrationMs',10, 'Windows',200, 'Kcps',[2 4]);
    end
    function imageChanged(~,~); imageWrites = imageWrites+1; end
end

function tickCrosshairTimers()
    timers = timerfindall('Name','NV_LAB_newStripScanCrosshair');
    for k = 1:length(timers)
        callback = timers(k).TimerFcn;
        callback(timers(k),[]);
    end
end
function label = stagePositionLabel(figure)
    controls = findobj(figure,'Style','text');
    for k = 1:numel(controls)
        value = controls(k).String;
        if ischar(value) && strncmp(value,'Stage:',6)
            label = controls(k);
            return
        end
    end
    error('Test:StageLabel','Stage position label is missing.');
end
function restoreCrosshairState(hadPosition,position,hadLease,lease)
    if hadPosition; setappdata(groot,'NV_LAB_newStripScanPosition',position);
    elseif isappdata(groot,'NV_LAB_newStripScanPosition'); rmappdata(groot,'NV_LAB_newStripScanPosition'); end
    if hadLease; setappdata(groot,'NV_LAB_newStripScanLease',lease);
    elseif isappdata(groot,'NV_LAB_newStripScanLease'); rmappdata(groot,'NV_LAB_newStripScanLease'); end
end

function closeResultWindows()
    figures = findall(groot, 'Tag','NV_LAB_newStripScanResult');
    for k = 1:numel(figures)
        view = getappdata(figures(k), 'NewStripScanResult');
        if ~isempty(view) && isvalid(view); delete(view); else; delete(figures(k)); end
    end
end
