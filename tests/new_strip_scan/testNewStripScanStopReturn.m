function testNewStripScanStopReturn()
% Real runner, fake motion/photon IO only. No hardware is initialized.
    config = struct('Centre',[10.5 20.5 30.5],'Order',[1 0 0], ...
        'Vectors',{{9:12,20.5,30.5}},'IntegrationMs',10,'SettleMs',0, ...
        'BackAndForth',false,'ReturnToCentre',false,'Laser','Green');
    plan = NewStripScanPlan.build(config);
    scenarios = 0;
    % MATLAB anonymous callbacks capture numeric values when constructed.
    % Reproduce the failed startup with a valid measured pose but a getter
    % frozen before Begin; then exercise the deferred nested-getter contract.
    motion = NewStripScanFakeMotion();
    api = deferredPositionInterface(motion,true);
    run = NewStripScanRunner(plan,api,@(~,~,~) 7);
    assert(~run.start(false) && strcmp(run.Status,'Failed'));
    assert(all(isnan(run.StartPosition)) && all(isfinite(motion.StartPosition)));
    assert(isempty(motion.Targets) && motion.EndCount == 1);
    scenarios = scenarios+1;
    motion = NewStripScanFakeMotion(); initial = motion.Position;
    api = deferredPositionInterface(motion,false);
    assert(all(isnan(api.StartPosition()))); % Not yet measured; never guess a centre.
    run = NewStripScanRunner(plan,api,@(~,~,~) 7);
    assert(run.start(false) && isequal(run.StartPosition,initial));
    run.advance(true); run.stop(true);
    assert(strcmp(run.Status,'Stopped') && isequal(motion.Position,initial) && isempty(run.LastError));
    scenarios = scenarios+1;
    % A genuinely invalid measured coordinate must still fail before movement.
    for bad = [NaN Inf]
        motion = NewStripScanFakeMotion(); motion.Position(2) = bad;
        run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 7);
        assert(~run.start(false) && strcmp(run.Status,'Failed'));
        assert(isempty(motion.Targets) && motion.EndCount == 1 && ~isempty(run.LastError));
        scenarios = scenarios+1;
    end
    % Every scan phase returns to the measured start, independently of the
    % normal-completion centre checkbox. Neither centre nor first pixel is start.
    for phase = 0:4
        motion = NewStripScanFakeMotion();
        initial = motion.Position;
        run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 7);
        run.start(false);
        for tick = 1:phase; run.advance(); end
        before = size(motion.Targets,1); data = run.Data; measured = run.Measured;
        motion.ReadDelay = 2; motion.InPositionDelay = 2;
        run.stop(true);
        assert(strcmp(run.Status,'Stopped') && ~run.Running,run.Message);
        assert(isequal(run.StartPosition,initial) && isequal(motion.Position,initial));
        assert(isequal(motion.Targets(end,:),initial) && size(motion.Targets,1) == before+1);
        assert(~isequal(initial,plan.Centre) && ~isequal(initial,NewStripScanPlan.point(plan,1)));
        assert(run.Measured == measured && isequaln(run.Data,data) && motion.EndCount == 1);
        assert(motion.StopCount == 0 && motion.CancelCount == 1,'Normal Stop invoked emergency HALT.');
        scenarios = scenarios+1;
    end
    % Reentrant Stop during the scan move cannot schedule another scan axis/pixel.
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 7);
    motion.OnMove = @stopInsideFirstMove;
    run.start(false); run.advance();
    assert(strcmp(run.Status,'Stopped') && run.Measured == 0 && size(motion.Targets,1) == 2);
    assert(isequal(motion.Targets(end,:),run.StartPosition) && motion.EndCount == 1);
    scenarios = scenarios+1;

    % Normal stop can decelerate over several polls. Do not return until that
    % motion finishes, and never set a HALT latch or report cancellation as error.
    motion = NewStripScanFakeMotion(); motion.ReadDelay = 100;
    motion.DecelerationReads = 3; motion.OnPrepareReturn = @afterDeceleration;
    run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 7);
    run.start(false); run.advance();
    before = motion.FullReads;
    run.stop(true);
    assert(strcmp(run.Status,'Stopped') && isempty(run.LastError) && isempty(run.ErrorReport),run.Message);
    assert(motion.FullReads >= before+5 && motion.StopCount == 0 && motion.CancelCount == 1);
    assert(isequal(motion.Position,run.StartPosition) && size(motion.Targets,1) == 2);
    scenarios = scenarios+1;

    % Acquisition must unwind and fully disable DAQ/output before any return.
    config.Acquisition = 'Naive (direct)'; config.Detector = 'Both';
    realPlan = NewStripScanPlan.build(config);
    photons = NewStripScanFakePhotons(); photons.FinishDelay = 0;
    photons.FenceDelay = 0; photons.ReadyDelay = 0;
    motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(photons.interface());
    run = NewStripScanRunner(realPlan,motion.interface(),acq.interface());
    photons.OnPoll = @stopSecondAcquisition;
    motion.OnMove = @verifyReturnOff;
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 1 && photons.Starts == 2,run.Message);
    assert(isfinite(run.Data(1)) && isnan(run.Data(2)) && size(motion.Targets,1) == 3);
    assert(photons.Ends == 1 && isequal(photons.Enables,[1 0]) && motion.EndCount == 1);
    assert(isequal(motion.Position,run.StartPosition));
    scenarios = scenarios+1;

    % Repeated normal Stop during return is idempotent, never an emergency HALT.
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 2);
    run.start(false); run.advance(true);
    motion.OnMove = @() run.stop(true);
    run.stop(true);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 1 && size(motion.Targets,1) == 2);
    assert(isequal(motion.Position,run.StartPosition) && motion.EndCount == 1 && motion.StopCount == 0);
    scenarios = scenarios+1;

    % Emergency HALT before/during return never authorizes recovery or retry.
    for during = [false true]
        motion = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 2);
        run.start(false); run.advance(true);
        if during; motion.OnMove = @() motion.stop();
        else; motion.OnPrepareReturn = @() motion.stop(); end
        run.stop(true);
        assert(strcmp(run.Status,'Stopped') && run.Measured == 1 && motion.EndCount == 1,run.Message);
        assert(size(motion.Targets,1) == 1+double(during));
        scenarios = scenarios+1;
    end
    % A return move failure and a readiness timeout retain data, halt and unlock.
    for failure = {'move','timeout'}
        motion = NewStripScanFakeMotion();
        run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 2);
        run.start(false); run.advance(true);
        if strcmp(failure{1},'move'); motion.FailMoveAt = 2;
        else; motion.ReadDelay = 100; end
        if strcmp(failure{1},'timeout')
            % Use a new zero-timeout run; ready scan points remain immediate.
            run.stop();
            quick = plan; quick.MoveTimeoutSeconds = 0;
            motion = NewStripScanFakeMotion();
            run = NewStripScanRunner(quick,motion.interface(),@(~,~,~) 2);
            run.start(false); run.advance(true); motion.ReadDelay = 100;
        end
        run.stop(true);
        assert(strcmp(run.Status,'Failed') && run.Measured == 1 && isfinite(run.Data(1)));
        assert(motion.EndCount == 1 && motion.Stopped && size(motion.Targets,1) == 2);
        assert(~isempty(run.LastError) && ~isempty(run.ErrorReport));
        scenarios = scenarios+1;
    end
    % Failed acquisition shutdown must forbid return, even when Stop requested it.
    photons = NewStripScanFakePhotons(); photons.Fault = 'end';
    motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(photons.interface());
    run = NewStripScanRunner(realPlan,motion.interface(),acq.interface());
    photons.OnFencePoll = @() run.stop(true);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && size(motion.Targets,1) == 1 && photons.Starts == 0);
    assert(photons.Ends == 1 && motion.EndCount == 1 && photons.Enables(end) == 0);
    scenarios = scenarios+1;
    % A genuinely failed normal-stop command is reported and must never return.
    motion = NewStripScanFakeMotion(); api = motion.interface();
    api.StopForReturn = @() error('Test:NormalStop','Injected normal-stop command failure.');
    run = NewStripScanRunner(plan,api,@(~,~,~) 7);
    run.start(false); run.advance(true); run.stop(true);
    assert(strcmp(run.Status,'Failed') && strcmp(run.LastError.identifier,'Test:NormalStop'));
    assert(run.Measured == 1 && isfinite(run.Data(1)) && size(motion.Targets,1) == 1);
    assert(motion.Stopped && motion.StopCount == 1 && motion.EndCount == 1);
    scenarios = scenarios+1;
    fprintf('PASS: %d Stop-and-return cases; saved start, cleanup before motion, cancellation, HALT, failure and timeout.\n',scenarios);
    function stopInsideFirstMove()
        if size(motion.Targets,1) == 1; run.stop(true); end
    end
    function afterDeceleration()
        assert(motion.BusyReads == 0,'Return started before the normal stop finished.');
        motion.ReadDelay = 0;
    end
    function stopSecondAcquisition()
        if run.Measured == 1; run.stop(true); end
    end
    function verifyReturnOff()
        if size(motion.Targets,1) <= 2; return; end
        assert(photons.Ends == 1 && photons.Enables(end) == 0 && strcmp(run.Status,'Returning'));
    end
end
function api = deferredPositionInterface(motion, frozen)
    initial = nan(1,3);
    api = motion.interface();
    api.Begin = @begin;
    if frozen; api.StartPosition = @() initial; else; api.StartPosition = @getPosition; end
    function started = begin(plan)
        started = motion.begin(plan);
        initial = motion.Position;
    end
    function position = getPosition(); position = initial; end
end
function complete(run)
    for tick = 1:100
        if ~run.Running; return; end
        run.advance();
    end
    error('Test:Timeout','Fake stop-and-return scan did not finish.');
end
