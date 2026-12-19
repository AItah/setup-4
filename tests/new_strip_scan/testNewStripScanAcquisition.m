function testNewStripScanAcquisition()
% Uses fake photons, fake motion and the real finite sequence builder only.
    root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
    addpath(genpath(fullfile(root,'src')));
    addpath(fileparts(mfilename('fullpath')));
    inert = NewStripScanAcquisition(); % Default adapter construction is hardware-free too.
    delete(inert);
    plan = configuration();
    [total, window, gap] = NewStripScanAcquisition.timing(plan);
    assert(total == 1e7 && window == 50000 && gap == 50000);
    scenarios = 0;
    for detector = {'SPCM1','SPCM2','Both'}
        for integration = [10 10.025 125.025]
            config = plan; config.Detector = detector{1}; config.IntegrationMs = integration;
            config = NewStripScanPlan.build(config);
            fake = NewStripScanFakePhotons(); fake.FinishDelay = 0; fake.FenceDelay = 0; fake.ReadyDelay = 0;
            motion = NewStripScanFakeMotion();
            acq = NewStripScanAcquisition(fake.interface()); acq.MaxWindows = 1000;
            run = NewStripScanRunner(config, motion.interface(), acq.interface());
            fake.OnPoll = @() assert(size(motion.Targets,1) == run.Measured+1, ...
                'Stage advanced before photon read completed.');
            assert(run.start(false)); complete(run);
            assert(strcmp(run.Status,'Completed'), run.Message);
            repetitions = ceil(integration*1000/50);
            batches = ceil(repetitions/acq.MaxWindows)*config.TotalPoints;
            assert(fake.Starts == batches && fake.Reads == batches && fake.Ends == 1);
            assert(sum(strcmp(fake.Events,'fence')) == batches, 'More than one arm fence per batch.');
            assert(isequal(fake.Enables, [1 0]));
            for channel = 1:config.ChannelCount
                values = run.Data(:,:,:,channel);
                assert(all(abs(values(:)-repetitions*channel/integration) < 1e-10));
                counts = run.Counts(:,:,:,channel);
                assert(all(counts(:) == repetitions*channel));
            end
            assert(all(run.IntegrationMs(:) == integration));
            assert(all(run.Windows(:) == repetitions));
            scenarios = scenarios+1;
            delete(run);
        end
    end
    % Bad timing never reaches a device or silently rounds the integration.
    for setting = {'tooShort','fractionalNs','badGap','badWindow'}
        invalid = plan;
        switch setting{1}
            case 'tooShort'; invalid.IntegrationMs = 10.0005;
            case 'fractionalNs'; invalid.IntegrationMs = 10.0000001;
            case 'badGap'; invalid.GapUs = 0;
            case 'badWindow'; invalid.WindowUs = NaN;
        end
        rejected = false;
        try
            NewStripScanPlan.build(invalid);
        catch
            rejected = true;
        end
        assert(rejected);
        scenarios = scenarios+1;
    end
    % Transfer latency is independent of Pulse Streamer completion.
    fake = NewStripScanFakePhotons(); motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    fake.OnPoll = @() assert(fake.Reads == run.Measured);
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Completed') && run.Measured == 2, run.Message);
    scenarios = scenarios+1;
    % Stop while the final marker is still transferring must not read or move.
    fake = NewStripScanFakePhotons(); motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    fake.OnReadyPoll = @() run.stop();
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 0 && fake.Reads == 0);
    assert(size(motion.Targets,1) == 1 && fake.Ends == 1 && fake.Enables(end) == 0);
    scenarios = scenarios+1;
    % Stop while arming must prevent the software trigger altogether.
    fake = NewStripScanFakePhotons(); motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    fake.OnFencePoll = @() run.stop();
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && fake.Starts == 0 && fake.Ends == 1 && run.Measured == 0);
    scenarios = scenarios+1;
    % Controller readiness lost during counting invalidates the whole point.
    fake = NewStripScanFakePhotons(); motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    fake.OnPoll = @losePosition;
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && run.Measured == 0 && all(isnan(run.Data(:))));
    assert(fake.Ends == 1 && motion.EndCount == 1);
    scenarios = scenarios+1;
    % Failed acquisition cleanup still releases the motion/UI ownership.
    fake = NewStripScanFakePhotons(); fake.Fault = 'end';
    motion = NewStripScanFakeMotion(); acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Failed') && run.Measured == 2 && motion.EndCount == 1 && fake.Ends == 1);
    scenarios = scenarios+1;

    % A failed point is never committed; previously completed data survive.
    for fault = {'overflow','overflowAfterRead','overflowDuringDrain','incomplete','width','length','negative','fenceTimeout','pulseTimeout'}
        fake = NewStripScanFakePhotons(); fake.FinishDelay = 0; fake.FenceDelay = 0; fake.ReadyDelay = 0;
        motion = NewStripScanFakeMotion();
        acq = NewStripScanAcquisition(fake.interface()); acq.TimeoutSeconds = 0;
        run = NewStripScanRunner(plan, motion.interface(), acq.interface());
        run.Updated = @injectFault;
        run.start(false); complete(run);
        assert(strcmp(run.Status,'Failed') && run.Measured == 1, run.Message);
        assert(isfinite(run.Data(1)) && isnan(run.Data(2)));
        assert(fake.Ends == 1 && isequal(fake.Enables,[1 0]) && motion.EndCount == 1);
        scenarios = scenarios+1;
    end
    % Reentrant Stop while photons are being acquired discards this point.
    fake = NewStripScanFakePhotons(); motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    fake.OnPoll = @() run.stop();
    run.start(false); complete(run);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 0 && all(isnan(run.Data(:))));
    assert(size(motion.Targets,1) == 1 && fake.Ends == 1 && fake.Enables(end) == 0);
    scenarios = scenarios+1;
    % Partial Begin failures still execute acquisition and movement cleanup.
    fake = NewStripScanFakePhotons(); fake.Fault = 'begin';
    motion = NewStripScanFakeMotion(); acq = NewStripScanAcquisition(fake.interface());
    run = NewStripScanRunner(plan, motion.interface(), acq.interface());
    assert(~run.start(false));
    assert(strcmp(run.Status,'Failed') && fake.Ends == 1 && motion.EndCount == 1 && isempty(motion.Targets));
    scenarios = scenarios+1;

    % Finite AOM timing compensates configured delays without wrapped pulses.
    pg = NewStripScanFakePulseConfig();
    for laser = {'Green','Red'}
        sequence = newStripScanPulseSequence([50000;50000;25000], 50000, laser{1}, pg);
        edges = sequence.perChannelEdgeTimes();
        names = {edges.name};
        assert(~any(ismember(names, {'MW','MW2','MW3','MW4'})));
        detector = edges(strcmp(names,'detector'));
        aom = 'greenLaser'; if strcmp(laser{1},'Red'); aom = 'STEDLaser'; end
        optical = edges(strcmp(names,aom));
        [on,off] = pg.channelName2Delays(aom);
        assert(max(abs(optical.pulsesStartTime+on-detector.pulsesStartTime)) < 1e-8);
        assert(max(abs(optical.pulsesEndTime+off-detector.pulsesEndTime)) < 1e-8);
        assert(max(abs(diff([detector.pulsesStartTime;detector.pulsesEndTime])*1000-[50000 50000 25000])) < 1e-7);
        assert(all(detector.pulsesStartTime > 0));
        pulses = sequence.getPulses();
        assert(isempty(fieldnames(pulses(end).onChannels)));
        scenarios = scenarios+1;
    end
    fprintf('PASS: %d hardware-free photon acquisition scenarios\n', scenarios);
    function injectFault(r)
        if r.Measured == 1
            fake.Fault = fault{1};
            if strcmp(fake.Fault,'fenceTimeout'); fake.FenceDelay = Inf; end
        end
    end
    function losePosition()
        motion.InPositionPattern = false(1,3);
    end
end
function plan = configuration()
    config = struct('Centre',[0 0 0], 'Order',[1 0 0], 'Vectors',{{[0 1],0,0}}, ...
        'IntegrationMs',10, 'SettleMs',0, 'BackAndForth',false, 'ReturnToCentre',false, ...
        'Laser','Green', 'Acquisition','Naive (direct)', 'Detector','Both','WindowUs',50,'GapUs',50);
    plan = NewStripScanPlan.build(config);
end
function complete(run)
    for tick = 1:100
        if ~run.Running; return; end
        run.advance();
    end
    error('Test:Timeout', 'Fake scan did not finish.');
end
