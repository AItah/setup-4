classdef NewStripScanFakeMotion < handle
    % No hardware references: deterministic motion double for the new scanner.
    properties
        Position = [10 20 30]
        Target = [10 20 30]
        Targets = zeros(0,3)
        ReadDelay = 0
        BusyReads = 0
        InPositionDelay = 0
        InPositionReads = 0
        InPositionPattern = []
        MovingPattern = []
        PositionOffsets = [0 0 0]
        BeginAllowed = true
        EndCount = 0
        StopCount = 0
        Stopped = false
        FailMoveAt = Inf
        FailReadAt = Inf
        Reads = 0
        FullReads = 0
        StateReads = 0
        OnMove = []
        StartPosition = [NaN NaN NaN]
        ControlledStop = false
        CancelCount = 0
        DecelerationReads = 2
        OnPrepareReturn = []
    end
    methods
        function api = interface(obj, lightState)
            api = struct('Begin', @(p) obj.begin(p), 'End', @() obj.finish(), ...
                'Move', @(p) obj.move(p), 'Read', @() obj.read(), ...
                'Check', @() obj.check(), 'Stop', @() obj.stop(), ...
                'StartPosition',@() obj.StartPosition,'StopForReturn',@() obj.stopForReturn(), ...
                'PrepareReturn',@() obj.prepareReturn());
            if nargin > 1 && lightState; api.State = @() obj.state(); end
        end
        function ok = begin(obj, ~)
            ok = obj.BeginAllowed;
            obj.StartPosition = obj.Position;
        end
        function move(obj, target)
            obj.Targets(end+1,:) = target;
            assert(size(obj.Targets,1) ~= obj.FailMoveAt, 'Fake:Move', 'Injected movement failure.');
            obj.Target = target;
            obj.BusyReads = obj.ReadDelay;
            obj.InPositionReads = obj.InPositionDelay;
            if ~isempty(obj.OnMove); obj.OnMove(); end
        end
        function state = read(obj)
            obj.FullReads = obj.FullReads+1;
            state = obj.sample();
        end
        function state = state(obj)
            obj.StateReads = obj.StateReads+1;
            state = obj.sample();
        end
        function state = sample(obj)
            obj.Reads = obj.Reads + 1;
            assert(obj.Reads ~= obj.FailReadAt, 'Fake:Read', 'Injected state read failure.');
            moving = obj.BusyReads > 0;
            if obj.BusyReads > 0
                obj.BusyReads = obj.BusyReads - 1;
            end
            if ~isempty(obj.MovingPattern)
                moving = obj.MovingPattern(min(obj.Reads, numel(obj.MovingPattern)));
            end
            if ~moving
                row = mod(obj.Reads-1, size(obj.PositionOffsets,1)) + 1;
                obj.Position = obj.Target + obj.PositionOffsets(row,:);
            end
            inPosition = repmat(~moving && obj.InPositionReads == 0, 1, 3);
            if ~moving && obj.InPositionReads > 0
                obj.InPositionReads = obj.InPositionReads - 1;
            end
            if ~isempty(obj.InPositionPattern)
                row = min(obj.Reads, size(obj.InPositionPattern,1));
                inPosition = obj.InPositionPattern(row,:);
            end
            state = struct('Position', obj.Position, 'Moving', moving, 'InPosition', inPosition);
        end
        function check(obj)
            assert(~obj.Stopped, 'NewStripScan:Stopped', 'Injected stop.');
        end
        function stop(obj)
            obj.StopCount = obj.StopCount + 1;
            obj.Stopped = true;
            obj.ControlledStop = false;
        end
        function stopForReturn(obj)
            obj.CancelCount = obj.CancelCount+1;
            obj.Stopped = true;
            obj.ControlledStop = true;
            obj.BusyReads = min(obj.BusyReads,obj.DecelerationReads);
        end
        function prepareReturn(obj)
            if ~isempty(obj.OnPrepareReturn); obj.OnPrepareReturn(); end
            assert(obj.ControlledStop,'NewStripScan:Stopped','Fake emergency HALT forbids return.');
            obj.ControlledStop = false;
            obj.Stopped = false;
        end
        function finish(obj)
            obj.EndCount = obj.EndCount + 1;
        end
    end
end
