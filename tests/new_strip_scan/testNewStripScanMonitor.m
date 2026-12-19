function testNewStripScanMonitor()
% Pure scheduling/interlock decisions; never constructs a controller or GUI.
    count = 0;
    for legacy = [false true]
        for lease = [false true]
            for moving = [false true]
                for tick = 1:4
                    policy = newStripScanMonitorPolicy(legacy,lease,moving,tick,2);
                    assert(policy.ScanActive == (legacy || lease));
                    if lease
                        assert(policy.ReadLive && policy.PollNow && policy.ScanActive);
                    elseif legacy
                        assert(~policy.ReadLive && policy.ScanActive);
                    else
                        assert(policy.ReadLive && policy.PollNow == (moving || mod(tick,2) == 0));
                    end
                    count = count+1;
                end
            end
        end
    end
    % A new scan polls even when the previous sample caught a stationary
    % interval between quick point moves, and even during lease-only cleanup.
    for legacy = [false true]
        policy = newStripScanMonitorPolicy(legacy,true,false,1,2);
        assert(policy.ReadLive && policy.PollNow && policy.ScanActive);
        count = count+1;
    end
    fprintf('PASS: %d scan-monitor cases; new scans stay live with manual moves blocked.\n',count);
    % Exercise the SAME read-sharing function used by the live window. Every
    % fallback is in-memory: no DLL, device, or modern uifigure is constructed.
    reads = {};
    io = struct('Position',@(ch) readValue('position',ch), ...
        'Target',@(ch) readValue('target',ch),'State',@(ch) readValue('state',ch), ...
        'Device',@() readValue('device',0));
    stamp = 730000;
    snapshot = struct('Lease','owned','DeviceId',uint32(7),'Position',[4.5 -6 7], ...
        'PositionTime',stamp-0.1/86400,'ChannelState',uint32([hex2dec('80080') 1 128]), ...
        'StateTime',stamp);
    live = newStripScanMonitorRead(io,snapshot,'owned',uint32(7),stamp);
    assert(live.Reads == 4 && numel(reads) == 4 && all(live.PositionOK) && all(live.StateOK));
    assert(isequal(live.Position,snapshot.Position) && isequal(live.State,snapshot.ChannelState));
    assert(isequal(live.Target,[10 11 12]) && live.PositionTime == snapshot.PositionTime);
    assert(isequal(reads,{'target0','target1','target2','device0'}));
    % A native move invalidates the shared snapshot; the monitor then performs
    % all real reads so Moving lamps and measured coordinates stay live.
    for invalid = {'missing','oldLease','oldDevice','oldPosition','oldState','future','badTime','badBits'}
        sample = snapshot;
        switch invalid{1}
            case 'missing'; sample = [];
            case 'oldLease'; sample.Lease = 'previous scan';
            case 'oldDevice'; sample.DeviceId = uint32(9);
            case 'oldPosition'; sample.PositionTime = stamp-1/86400;
            case 'oldState'; sample.StateTime = stamp-1/86400;
            case 'future'; sample.PositionTime = stamp+1; sample.StateTime = stamp+1;
            case 'badTime'; sample.PositionTime = {}; sample.StateTime = struct();
            case 'badBits'; sample.ChannelState = [0 0.5 NaN];
        end
        reads = {};
        live = newStripScanMonitorRead(io,sample,'owned',uint32(7),stamp);
        expected = 10;
        if ismember(invalid{1},{'oldPosition','oldState','badBits'}); expected = 7; end
        assert(live.Reads == expected && numel(reads) == expected);
        assert(all(live.PositionOK) && all(live.StateOK));
        if ismember(invalid{1},{'oldPosition','missing','future','badTime'})
            assert(isequal(live.Position,[-1 2 3]) && live.PositionTime == stamp);
        end
    end
    reads = {};
    live = newStripScanMonitorRead(io,snapshot,[],uint32(7),stamp);
    assert(live.Reads == 10, 'No active lease must mean ordinary direct monitoring.');
    % Failed fresh reads are exposed, never covered by stale shared values.
    io.Position = @(ch) failedRead(ch);
    live = newStripScanMonitorRead(io,[],'owned',uint32(7),stamp);
    assert(~any(live.PositionOK) && all(live.TargetOK) && all(live.StateOK));
    fprintf('PASS: live monitor uses 4 rather than 10 reads with fresh telemetry; stale/moving/foreign/failed reads fall back safely.\n');
    function [value,ok] = readValue(kind,ch)
        reads{end+1} = [kind num2str(ch)];
        ok = true;
        switch kind
            case 'position'; positions = [-1 2 3]; value = positions(ch+1)*1e6;
            case 'target'; value = (10+ch)*1e6;
            otherwise; value = int32(128);
        end
    end
    function [value,ok] = failedRead(~)
        value = 0; ok = false;
    end
end
