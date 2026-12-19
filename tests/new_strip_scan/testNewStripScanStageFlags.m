function testNewStripScanStageFlags()
% Real adapter flag conversion with copied state only. No stage/SDK objects.
    names = {'forceStop','scanRunning','tiltCorrectionEnable'};
    base = struct('id',uint32(7), 'forceStop',[], 'scanRunning',0, 'tiltCorrectionEnable',false);
    values = {[],false,true,0,1,uint8(0),int32(1),single(0)};
    count = 0;
    for k = 1:numel(names)
        for v = 1:numel(values)
            raw = base; raw.(names{k}) = values{v};
            flags = newStripScanStageFlags(raw);
            for f = 1:numel(names)
                assert(islogical(flags.(names{f})) && isscalar(flags.(names{f})));
            end
            expected = ~isempty(values{v}) && logical(values{v});
            assert(flags.(names{k}) == expected && isequal(flags.id,raw.id));
            assert(isequaln(raw.(names{k}),values{v}), 'A copied-state check changed the input.');
            count = count+1;
        end
    end
    % Malformed/ambiguous values cannot silently clear a HALT or active scan.
    invalid = {[0 1],[0;0],NaN,Inf,-1,2,1i,'0',{},struct(),string('1')};
    for k = 1:numel(names)
        for v = 1:numel(invalid)
            raw = base; raw.(names{k}) = invalid{v};
            rejected = false;
            try
                newStripScanStageFlags(raw);
            catch err
                rejected = strcmp(err.identifier,'NewStripScan:StageState');
            end
            assert(rejected, 'Invalid stage flag was accepted.');
            count = count+1;
        end
    end
    % Exercise the runner's initial Check with the driver's actual empty flag.
    config = struct('Centre',[10 20 30], 'Order',[1 0 0], 'Vectors',{{[9 10],20,30}}, ...
        'IntegrationMs',10, 'SettleMs',0, 'BackAndForth',false, 'ReturnToCentre',false);
    plan = NewStripScanPlan.build(config);
    raw = base; allowRecovery = false;
    fake = NewStripScanFakeMotion(); api = fake.interface(); api.Check = @checkFlags;
    run = NewStripScanRunner(plan,api,@(~,~,~) 3);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Completed') && run.Measured == 2, run.Message);
    assert(isempty(raw.forceStop), 'Adapter must not initialize/change the original driver flag.');
    count = count+1;

    % A new HALT still stops before further motion/acquisition.
    raw = base; allowRecovery = false;
    fake = NewStripScanFakeMotion(); fake.OnMove = @latchHalt;
    api = fake.interface(); api.Check = @checkFlags;
    run = NewStripScanRunner(plan,api,@(~,~,~) 3);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 0 && size(fake.Targets,1) == 1);
    assert(fake.StopCount == 1 && fake.EndCount == 1 && raw.forceStop == 1);
    count = count+1;

    % Existing HALT recovery remains delegated to the movement path.
    raw = base; raw.forceStop = 1;
    flags = newStripScanStageFlags(raw); allowRecovery = flags.forceStop;
    fake = NewStripScanFakeMotion(); fake.OnMove = @recoverHalt;
    api = fake.interface(); api.Check = @checkFlags;
    run = NewStripScanRunner(plan,api,@(~,~,~) 3);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Completed') && run.Measured == 2 && raw.forceStop == 0);
    count = count+1;

    % Invalid state fails at Check, before the first move is dispatched.
    raw = base; raw.forceStop = [0 1]; allowRecovery = false;
    fake = NewStripScanFakeMotion(); api = fake.interface(); api.Check = @checkFlags;
    run = NewStripScanRunner(plan,api,@(~,~,~) 3);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && isempty(fake.Targets) && run.Measured == 0);
    assert(strcmp(run.LastError.identifier,'NewStripScan:StageState'));
    count = count+1;
    fprintf('PASS: %d copied-stage-flag regressions, including empty startup flags, HALT and recovery.\n',count);

    function checkFlags()
        fake.check();
        state = newStripScanStageFlags(raw);
        assert(~state.forceStop || allowRecovery, 'NewStripScan:Stopped', 'The stage was halted.');
        assert(~state.scanRunning && ~state.tiltCorrectionEnable, ...
            'NewStripScan:Busy', 'Fake stage is busy or tilted.');
    end
    function latchHalt()
        raw.forceStop = 1;
    end
    function recoverHalt()
        raw.forceStop = 0; % Stand-in for the unchanged driver's confirmed Move.
        allowRecovery = false;
    end
end
function complete(run)
    for tick = 1:100
        if ~run.Running; return; end
        run.advance();
    end
    error('Test:Timeout','Fake stage-flag scan did not finish.');
end
