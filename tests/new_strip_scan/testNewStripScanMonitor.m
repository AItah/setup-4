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
end
