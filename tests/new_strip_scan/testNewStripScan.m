function testNewStripScan()
% Hardware-free regression suite. Does NOT construct the real stage adapter,
% call Setup.init/main, load a DLL, open a controller, or issue any movement.
    root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
    addpath(genpath(fullfile(root, 'src')));
    addpath(fileparts(mfilename('fullpath')));
    count = 0;

    % Every axis permutation/subset, with both scan directions and non-square
    % data: detects transposes, XYZ/channel mistakes, and layer snake errors.
    for n = 1:3
        subsets = nchoosek(1:3, n);
        for s = 1:size(subsets,1)
            orders = perms(subsets(s,:));
            for p = 1:size(orders,1)
                for snake = [false true]
                    config = configuration();
                    config.Order = [0 0 0];
                    config.Order(orders(p,:)) = 1:n;
                    config.BackAndForth = snake;
                    for a = find(config.Order == 0)
                        config.Vectors{a} = config.Centre(a);
                    end
                    plan = NewStripScanPlan.build(config);
                    fake = NewStripScanFakeMotion();
                    fake.ReadDelay = 2;
                    calls = 0;
                    run = NewStripScanRunner(plan, fake.interface(), @measure);
                    assert(run.start(false));
                    assert(all(isnan(run.Data(:))));
                    complete(run);
                    assert(strcmp(run.Status, 'Completed'), run.Message);
                    assert(calls == plan.TotalPoints && run.Measured == plan.TotalPoints);
                    assert(fake.EndCount == 1 && fake.StopCount == 0);
                    visited = false(plan.Shape);
                    for point = 1:plan.TotalPoints
                        [xyz, sub, index] = NewStripScanPlan.point(plan, point);
                        assert(~visited(index)); visited(index) = true;
                        assert(isequal(fake.Targets(point,:), xyz));
                        assert(run.Data(index) == encoded(xyz));
                        xy = xyz(plan.Axes(1));
                        if n > 1; xy(2) = xyz(plan.Axes(2)); end
                        [near, nearSub, nearIndex] = NewStripScanPlan.nearest(plan, xy, sub(3));
                        assert(isequal(near, xyz) && isequal(nearSub, sub) && nearIndex == index);
                        strip = floor((point-1)/plan.Counts(1));
                        expected = mod(point-1, plan.Counts(1))+1;
                        if snake && mod(strip,2) == 1; expected = plan.Counts(1)+1-expected; end
                        assert(sub(2) == expected);
                    end
                    assert(all(visited(:)));
                    count = count + 1;
                    delete(run);
                end
            end
        end
    end

    % A selected region changes only a value copy and preserves its grid.
    plan = NewStripScanPlan.build(configuration());
    next = NewStripScanPlan.region(plan, [9.1 10.9; 19.1 21.9]);
    assert(isequal(next.Vectors{1}, [9 10 11]));
    assert(isequal(next.Vectors{2}, [19 20 21 22]));
    assert(isequal(plan.Vectors{1}, [9 10 11 12]));
    assert(isequal(plan.Centre, [10.5 20.5 30.5]));
    expectError(@() NewStripScanPlan.region(plan, [10 10;20 21]));

    % Stop at each execution phase, including reentrant GUI stop during a
    % blocking existing movement and during the acquisition callback.
    for phase = 0:4
        plan = smallPlan();
        fake = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 7);
        assert(run.start(false));
        for tick = 1:phase; run.advance(); end
        measured = run.Measured;
        moves = size(fake.Targets,1);
        run.stop();
        run.advance();
        assert(strcmp(run.Status,'Stopped') && run.Measured == measured);
        assert(nnz(isfinite(run.Data)) == measured && size(fake.Targets,1) == moves);
        assert(fake.EndCount == 1 && fake.StopCount >= 1);
        count = count + 1;
    end
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 9);
    fake.OnMove = @() run.stop();
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 0 && size(fake.Targets,1) == 1);
    fake = NewStripScanFakeMotion(); fake.ReadDelay = 100;
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 9);
    run.start(false); run.advance(); run.advance();
    assert(run.Measured == 0 && fake.BusyReads > 0);
    run.stop(); run.advance();
    assert(strcmp(run.Status,'Stopped') && size(fake.Targets,1) == 1 && fake.EndCount == 1);
    count = count + 1;
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(smallPlan(), fake.interface(), @stopAcquisition);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 0 && all(isnan(run.Data(:))));

    % A UI callback stopping on the final point must suppress return motion.
    fake = NewStripScanFakeMotion();
    plan = smallPlan(); plan.ReturnToCentre = true;
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 3);
    run.Updated = @stopAtLastPoint;
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == plan.TotalPoints);
    assert(size(fake.Targets,1) == plan.TotalPoints);

    % Movement failure and acquisition failure retain preceding data and
    % release exactly once. Invalid or failed acquisition cannot create zeros.
    fake = NewStripScanFakeMotion(); fake.FailMoveAt = 3;
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 5);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && run.Measured == 2 && nnz(isfinite(run.Data)) == 2);
    assert(fake.EndCount == 1 && fake.StopCount == 1);
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(smallPlan(), fake.interface(), @failAcquisition);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && run.Measured == 1 && fake.EndCount == 1);
    assert(isa(run.LastError,'MException') && strcmp(run.LastError.identifier,'Fake:Acquisition'));
    assert(~isempty(strfind(run.ErrorReport,'failAcquisition')) && ~isempty(run.LastError.stack));
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) NaN);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && run.Measured == 0 && all(isnan(run.Data(:))));
    fake = NewStripScanFakeMotion(); fake.FailReadAt = 2;
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 2);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && fake.StopCount == 1 && fake.EndCount == 1);

    % Completion waits for the return-to-centre movement too.
    fake = NewStripScanFakeMotion(); fake.ReadDelay = 3;
    plan = smallPlan(); plan.ReturnToCentre = true;
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 4);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Completed') && isequal(fake.Position, plan.Centre));
    assert(size(fake.Targets,1) == plan.TotalPoints+1);
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 4);
    fake.OnMove = @stopDuringReturn;
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == plan.TotalPoints && fake.EndCount == 1);
    count = count + 1;
    fake = NewStripScanFakeMotion(); fake.ReadDelay = 100;
    plan = smallPlan(); plan.MoveTimeoutSeconds = 0;
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 1);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && run.Measured == 0 && fake.StopCount == 1);
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 1);
    run.Updated = @(~) error('Test:UI', 'Injected result-window failure.');
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && fake.StopCount == 1 && fake.EndCount == 1);
    count = count + 1;

    % Integration is passed through without turning it into a sleep. Settling
    % has its own phase. Large integration must not stall simulated acquisition.
    fake = NewStripScanFakeMotion();
    plan = smallPlan(); plan.IntegrationMs = 1e8; plan.SettleMs = 25;
    run = NewStripScanRunner(plan, fake.interface(), @(ms,~,~) ms);
    run.start(false); run.advance(); run.advance(); run.advance();
    assert(run.Measured == 0);
    pause(0.03); run.advance(); run.advance();
    assert(run.Measured == 1 && run.Data(1) == 1e8);
    run.stop();
    assert(isfinite(newStripScanSimulatedMeasurement(5, [1 2 3], struct())));

    % Declined confirmation cannot move, acquire, or hold an interlock.
    fake = NewStripScanFakeMotion(); fake.BeginAllowed = false;
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 0);
    assert(~run.start(false) && isempty(fake.Targets) && fake.EndCount == 0);
    bad = configuration(); bad.Order = [1 1 0];
    expectError(@() NewStripScanPlan.build(bad));
    bad = configuration(); bad.IntegrationMs = 0;
    expectError(@() NewStripScanPlan.build(bad));
    bad = configuration(); bad.Vectors{1} = [1 NaN];
    expectError(@() NewStripScanPlan.build(bad));
    count = count + 15;

    % Also exercise the real fixed-spacing timer with fake motion.
    fake = NewStripScanFakeMotion();
    run = NewStripScanRunner(smallPlan(), fake.interface(), @(~,~,~) 6);
    assert(run.start());
    timeout = tic;
    while run.Running && toc(timeout) < 8; pause(0.03); end
    assert(strcmp(run.Status,'Completed') && fake.EndCount == 1);
    assert(isempty(timerfind('Name','NV_LAB_newStripScanRunner')));
    count = count + 1;
    fprintf('PASS: %d hardware-free scan scenarios; no controller/API constructed.\n', count);
    testNewStripScanReadiness();
    testNewStripScanStopReturn();
    testNewStripScanGraphics();
    testNewStripScanAcquisition();
    testNewStripScanGuiLabels();
    testNewStripScanStageFlags();
    testNewStripScanMonitor();
    testNewStripScanPerformance();
    testNewStripScanBackendPerformance();
    files = [dir(fullfile(root,'src','Gui','Main','NewStripScan*.m')); ...
        dir(fullfile(root,'src','Gui','Main','newStripScan*.m')); ...
        dir(fullfile(root,'src','Gui','Main','openStripScanWindow.m')); ...
        dir(fullfile(root,'src','Gui','Main','openNewScanWindow.m'))];
    [~, uniqueFiles] = unique({files.name});
    files = files(uniqueFiles);
    for f = 1:numel(files)
        issues = checkcode(fullfile(root,'src','Gui','Main',files(f).name), '-id');
        for item = 1:numel(issues)
            fprintf('CHECKCODE %s:%d: %s\n', files(f).name, issues(item).line, issues(item).message);
        end
        assert(isempty(issues), 'Resolve Code Analyzer messages before completing validation.');
    end
    fprintf('PASS: Code Analyzer clean for all new-button scan files.\n');

    function value = measure(ms, xyz, context)
        assert(ms == config.IntegrationMs);
        assert(fake.BusyReads == 0 && isequal(xyz, fake.Position));
        assert(~context.IsStopped() && isequal(context.Plan, plan));
        calls = calls + 1;
        value = encoded(xyz);
    end
    function value = stopAcquisition(~,~,~)
        run.stop(); value = 123;
    end
    function value = failAcquisition(~,~,context)
        assert(context.PointNumber ~= 2, 'Fake:Acquisition', 'Injected acquisition failure.');
        value = 8;
    end
    function stopAtLastPoint(r)
        if r.Running && r.Measured == r.Plan.TotalPoints; r.stop(); end
    end
    function stopDuringReturn()
        if size(fake.Targets,1) > run.Plan.TotalPoints; run.stop(); end
    end
end

function config = configuration()
    config = struct('Centre', [10.5 20.5 30.5], 'Order', [1 2 3], ...
        'Vectors', {{[9 10 11 12], [19 20 21 22 23], [30 31]}}, ...
        'IntegrationMs', 17, 'SettleMs', 0, 'BackAndForth', false, ...
        'ReturnToCentre', false, 'Laser', 'Green');
end
function plan = smallPlan()
    config = configuration();
    config.Order = [1 0 0];
    config.Vectors{2} = config.Centre(2); config.Vectors{3} = config.Centre(3);
    plan = NewStripScanPlan.build(config);
end
function value = encoded(xyz)
    value = xyz(1)*10000 + xyz(2)*100 + xyz(3);
end
function complete(run)
    for tick = 1:2000
        if ~run.Running; return; end
        run.advance();
    end
    error('Test:Timeout', 'Fake scan did not finish.');
end
function expectError(callback)
    didFail = false;
    try; callback(); catch; didFail = true; end
    assert(didFail, 'Expected invalid parameters to be rejected.');
end
