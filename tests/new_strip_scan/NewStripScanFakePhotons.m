classdef NewStripScanFakePhotons < handle
    % Entirely in-memory acquisition transport. No SDK, network or DAQ objects.
    properties
        Events = {}
        Widths = []
        Channels = 1
        Batches = 0
        Starts = 0
        Reads = 0
        Enables = []
        Ends = 0
        FinishDelay = 2
        FenceDelay = 2
        ReadyDelay = 2
        Polls = 0
        FencePolls = 0
        ReadyPolls = 0
        OnPoll = []
        OnFencePoll = []
        OnReadyPoll = []
        Fault = ''
        Overflow = 0
        Phase = 'idle'
    end
    methods
        function io = interface(obj)
            io = struct('Begin', @(p) obj.begin(p), 'Enable', @(b) obj.enable(b), ...
                'Check', @() obj.check(), 'Arm', @(w,g,p,c) obj.arm(w,g,p,c), ...
                'Start', @() obj.start(), 'Finished', @() obj.finished(), ...
                'Ready', @() obj.ready(), 'Read', @() obj.read(), ...
                'Off', @() obj.off(), 'CloseBatch', @() obj.closeBatch(), ...
                'Fence', @() obj.fence(), 'FenceReady', @(f) obj.fenceReady(f), ...
                'Overflows', @() obj.overflows(), 'End', @() obj.release());
        end
        function begin(obj, plan)
            obj.Channels = plan.ChannelCount;
            obj.Events{end+1} = 'begin';
            assert(~strcmp(obj.Fault,'begin'), 'Test:Begin', 'Fake setup failure.');
        end
        function enable(obj, tf)
            obj.Enables(end+1) = tf;
        end
        function check(~)
        end
        function arm(obj, widths, ~, ~, ~)
            obj.Widths = widths;
            obj.Batches = obj.Batches+1;
            obj.Polls = 0; obj.ReadyPolls = 0; obj.Phase = 'armed';
            obj.Events{end+1} = 'arm';
        end
        function start(obj)
            assert(strcmp(obj.Events{end}, 'fenceReady'), 'Pulse started before arm fence.');
            obj.Starts = obj.Starts+1; obj.Phase = 'running';
            obj.Events{end+1} = 'start';
        end
        function tf = finished(obj)
            obj.Events{end+1} = 'finishedPoll';
            obj.Polls = obj.Polls+1;
            if ~isempty(obj.OnPoll); obj.OnPoll(); end
            tf = obj.Polls > obj.FinishDelay;
            if strcmp(obj.Fault,'pulseTimeout'); tf = false; end
            if tf
                if ~strcmp(obj.Phase,'drained'); obj.Phase = 'finished'; end
                if strcmp(obj.Fault,'overflow'); obj.Overflow = 1; end
            end
        end
        function tf = ready(obj)
            assert(ismember(obj.Phase,{'running','finished','drained'}), 'Data checked before software trigger.');
            obj.ReadyPolls = obj.ReadyPolls+1;
            if ~isempty(obj.OnReadyPoll); obj.OnReadyPoll(); end
            if strcmp(obj.Fault,'overflowDuringDrain'); obj.Overflow = 1; end
            tf = obj.ReadyPolls > obj.ReadyDelay && ~strcmp(obj.Fault,'incomplete');
            if tf
                if ~strcmp(obj.Phase,'drained'); obj.Events{end+1} = 'dataReady'; end
                obj.Phase = 'drained';
            end
        end
        function data = read(obj)
            obj.Reads = obj.Reads+1;
            assert(strcmp(obj.Phase,'drained'), 'Reading while hardware still produces data.');
            obj.Events{end+1} = 'read';
            counts = repmat(1:obj.Channels, numel(obj.Widths), 1);
            widths = repmat(obj.Widths*1000, 1, obj.Channels);
            if strcmp(obj.Fault,'width'); widths(end,:) = 0; end
            if strcmp(obj.Fault,'length'); counts = counts(1:end-1,:); end
            if strcmp(obj.Fault,'negative'); counts(1) = -1; end
            if strcmp(obj.Fault,'overflowAfterRead'); obj.Overflow = 1; end
            data = struct('Counts', counts, 'WidthsPs', widths);
        end
        function off(obj)
            obj.Events{end+1} = 'off';
        end
        function closeBatch(obj)
            obj.Events{end+1} = 'close';
        end
        function value = fence(obj)
            obj.FencePolls = 0;
            value = 1;
            obj.Events{end+1} = 'fence';
        end
        function tf = fenceReady(obj, ~)
            obj.FencePolls = obj.FencePolls+1;
            if ~isempty(obj.OnFencePoll); obj.OnFencePoll(); end
            tf = obj.FencePolls > obj.FenceDelay && ~strcmp(obj.Fault,'fenceTimeout');
            if tf
                obj.Events{end+1} = 'fenceReady';
                if strcmp(obj.Phase,'finished'); obj.Phase = 'drained'; end
            end
        end
        function value = overflows(obj)
            value = obj.Overflow;
            obj.Overflow = 0;
        end
        function release(obj)
            obj.Ends = obj.Ends+1;
            obj.off(); obj.closeBatch(); obj.enable(false);
            obj.Events{end+1} = 'end';
            assert(~strcmp(obj.Fault,'end'), 'Test:Cleanup', 'Fake cleanup failure.');
        end
    end
end
