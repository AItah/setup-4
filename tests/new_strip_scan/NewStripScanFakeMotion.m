classdef NewStripScanFakeMotion < handle
    % No hardware references: deterministic motion double for the new scanner.
    properties
        Position = [10 20 30]
        Target = [10 20 30]
        Targets = zeros(0,3)
        ReadDelay = 0
        BusyReads = 0
        BeginAllowed = true
        EndCount = 0
        StopCount = 0
        Stopped = false
        FailMoveAt = Inf
        FailReadAt = Inf
        Reads = 0
        OnMove = []
    end
    methods
        function api = interface(obj)
            api = struct('Begin', @(p) obj.begin(p), 'End', @() obj.finish(), ...
                'Move', @(p) obj.move(p), 'Read', @() obj.read(), ...
                'Check', @() obj.check(), 'Stop', @() obj.stop());
        end
        function ok = begin(obj, ~)
            ok = obj.BeginAllowed;
        end
        function move(obj, target)
            obj.Targets(end+1,:) = target;
            assert(size(obj.Targets,1) ~= obj.FailMoveAt, 'Fake:Move', 'Injected movement failure.');
            obj.Target = target;
            obj.BusyReads = obj.ReadDelay;
            if ~isempty(obj.OnMove); obj.OnMove(); end
        end
        function state = read(obj)
            obj.Reads = obj.Reads + 1;
            assert(obj.Reads ~= obj.FailReadAt, 'Fake:Read', 'Injected state read failure.');
            moving = obj.BusyReads > 0;
            if moving
                obj.BusyReads = obj.BusyReads - 1;
            else
                obj.Position = obj.Target;
            end
            state = struct('Position', obj.Position, 'Moving', moving);
        end
        function check(obj)
            assert(~obj.Stopped, 'NewStripScan:Stopped', 'Injected stop.');
        end
        function stop(obj)
            obj.StopCount = obj.StopCount + 1;
            obj.Stopped = true;
        end
        function finish(obj)
            obj.EndCount = obj.EndCount + 1;
        end
    end
end
