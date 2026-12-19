function testNewStripScanReadiness()
% Controller-readiness regressions. Fake state only; no real adapter or SDK.

    % Reproduce the reported problem: arrival read is exact, then stationary
    % encoder readings vary by several nm while the controller stays In position.
    fake = NewStripScanFakeMotion();
    fake.PositionOffsets = [0 0 0; 0.006 -0.009 0.007; -0.008 0.011 -0.005];
    plan = makePlan(); plan.ReturnToCentre = true;
    run = NewStripScanRunner(plan, fake.interface(), @(~,xyz,~) xyz(2));
    run.start(false); complete(run);
    assert(strcmp(run.Status, 'Completed'), run.Message);
    assert(run.Measured == plan.TotalPoints && all(abs(run.Data(:)-plan.Centre(2)) > 0.001));
    assert(fake.StopCount == 0 && fake.EndCount == 1);

    % A stopped motor is not enough: wait for the controller's In position.
    fake = NewStripScanFakeMotion(); fake.InPositionDelay = 3;
    run = NewStripScanRunner(makePlan(), fake.interface(), @(~,~,~) 7);
    run.start(false); run.advance();
    for tick = 1:3; run.advance(); end
    assert(run.Running && run.Measured == 0 && all(isnan(run.Data(:))));
    complete(run);
    assert(strcmp(run.Status, 'Completed') && run.Measured == run.Plan.TotalPoints);

    % If one axis loses In position during settling, wait and restart the full
    % separate settling delay, with no new movement command or lost data.
    fake = NewStripScanFakeMotion();
    fake.InPositionPattern = logical([1 1 1; 0 1 1; 1 1 1]);
    plan = makePlan(); plan.SettleMs = 25;
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 8);
    run.start(false); run.advance(); run.advance();
    pause(0.03); run.advance(); % controller loses readiness after the first delay
    assert(run.Running && run.Measured == 0);
    run.advance(); run.advance(); % readiness restored, fresh settling period
    assert(run.Measured == 0 && size(fake.Targets,1) == 1);
    pause(0.03);
    for tick = 1:2
        if run.Measured == 0; run.advance(); end
    end
    assert(run.Measured == 1 && size(fake.Targets,1) == 1);
    run.stop();

    % Readiness can also drop immediately before acquisition, including on a
    % fixed axis. Do not measure until all XYZ axes report In position again.
    fake = NewStripScanFakeMotion();
    fake.InPositionPattern = logical([1 1 1; 1 1 1; 1 0 1; 1 1 1]);
    run = NewStripScanRunner(makePlan(), fake.interface(), @(~,~,~) 9);
    run.start(false);
    for tick = 1:4; run.advance(); end
    assert(run.Running && run.Measured == 0 && size(fake.Targets,1) == 1);
    complete(run);
    assert(strcmp(run.Status, 'Completed') && run.Measured == run.Plan.TotalPoints);

    % Even with In position asserted, an active move must prevent measurement.
    fake = NewStripScanFakeMotion();
    fake.MovingPattern = logical([0 1 0]);
    fake.InPositionPattern = true(1,3);
    run = NewStripScanRunner(makePlan(), fake.interface(), @(~,~,~) 10);
    run.start(false);
    for tick = 1:3; run.advance(); end
    assert(run.Running && run.Measured == 0);
    complete(run);
    assert(strcmp(run.Status, 'Completed'));

    % Missing controller readiness times out; it cannot silently acquire.
    fake = NewStripScanFakeMotion(); fake.InPositionPattern = logical([1 0 1]);
    plan = makePlan(); plan.MoveTimeoutSeconds = 0;
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 11);
    run.start(false); complete(run);
    assert(strcmp(run.Status, 'Failed') && run.Measured == 0 && fake.StopCount == 1 && fake.EndCount == 1);
    assert(~isempty(strfind(run.Message, 'In position X=1, Y=0, Z=1'))); %#ok<STREMP>

    % The watchdog survives re-entry into wait after readiness drops.
    fake = NewStripScanFakeMotion();
    fake.InPositionPattern = logical([1 1 1; 0 1 1]);
    run = NewStripScanRunner(plan, fake.interface(), @(~,~,~) 12);
    run.start(false); complete(run);
    assert(strcmp(run.Status, 'Failed') && run.Measured == 0 && fake.EndCount == 1);

    % Stop also works while a stationary controller is still not In position.
    fake = NewStripScanFakeMotion(); fake.InPositionDelay = 100;
    run = NewStripScanRunner(makePlan(), fake.interface(), @(~,~,~) 13);
    run.start(false); run.advance(); run.advance(); run.stop(); run.advance();
    assert(strcmp(run.Status, 'Stopped') && run.Measured == 0 && size(fake.Targets,1) == 1 && fake.EndCount == 1);
    fprintf('PASS: 8 controller In-position regressions, including stationary encoder noise, readiness loss, timeout and Stop.\n');
end

function plan = makePlan()
    config = struct('Centre', [10 20 30], 'Order', [1 0 0], ...
        'Vectors', {{[9 10 11], 20, 30}}, 'IntegrationMs', 17, 'SettleMs', 0, ...
        'BackAndForth', false, 'ReturnToCentre', false, 'Laser', 'Green');
    plan = NewStripScanPlan.build(config);
end

function complete(run)
    for tick = 1:500
        if ~run.Running; return; end
        run.advance();
    end
    error('Test:Timeout', 'Fake readiness scan did not complete.');
end
