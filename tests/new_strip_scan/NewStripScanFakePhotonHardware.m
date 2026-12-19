classdef NewStripScanFakePhotonHardware < handle
    % Implements the registered-object APIs used by the real photon adapter.
    % Everything is in memory: no SDK, sockets, DAQ, or physical stage.
    properties
        ps
        tt
        tagger
        bUseAltCounter = false
        timeTaggerCount1ChannelName = 'counts1'
        timeTaggerCount2ChannelName = 'counts2'
        timeTaggerPGChannelName = 'marker'
        triggerStart
        triggerMode
        sequence
        userSequence
        delayFixed = false
        delayFixedSequence = []
        delayFixedSequenceMap
        repeats = 1
        fixDelays = true
        sequencePeriodMultiple = 0
        sequenceInMemory = false
        onChannelsBinary = 0
        Groups = {}
        ActiveWidths = []
        Uploads = 0
        Rearms = 0
        Starts = 0
        Constants = 0
        GroupsCreated = 0
        CountersCreated = 0
        Deleted = 0
        Fences = 0
        GroupStops = 0
        GroupClears = 0
        GroupStarts = 0
        Enables = []
        FailRearm = false
        FailStart = false
        OnStart = []
        OnFence = []
        ReadyDelays = [0 0]
        EnabledHistory = []
    end
    methods
        function obj = NewStripScanFakePhotonHardware()
            obj.ps = obj; obj.tt = obj; obj.tagger = obj;
            obj.triggerStart = PSTriggerStart.HardwareRising;
            obj.triggerMode = PSTriggerMode.Single;
            obj.sequence = Sequence(Pulse(1,{})); obj.userSequence = obj.sequence;
            obj.delayFixedSequenceMap = containers.Map();
        end
        function value = resources(obj)
            value = struct('PG',obj,'SPCM',obj,'UnusedChannel',-999);
        end
        function tf = isStreaming(~); tf = false; end
        function names = channelNames(~); names = {'greenLaser','STEDLaser','detector'}; end
        function [on,off] = channelName2Delays(~,~); on = 0; off = 0; end
        function value = getInvertedChannel(~,~); value = -2; end
        function resetTimeRead(~); end
        function setSPCMEnable(obj,tf); obj.Enables(end+1) = tf; end
        function setTrigger(obj,start,mode); obj.triggerStart = start; obj.triggerMode = mode; end
        function constant(obj,~); obj.Constants = obj.Constants+1; end
        function forceFinal(~); end
        function setSequence(obj,sequence)
            obj.userSequence = sequence;
            obj.sequence = sequence.copySequence();
            obj.delayFixed = false;
            obj.sequenceInMemory = false;
        end
        function sendToHardware(obj)
            obj.Uploads = obj.Uploads+1;
            edges = obj.sequence.perChannelEdgeTimes();
            marker = edges(strcmp({edges.name},'detector'));
            obj.ActiveWidths = [];
            if ~isempty(marker)
                obj.ActiveWidths = (marker.pulsesEndTime-marker.pulsesStartTime)'*1000;
            end
        end
        function tf = rearm(obj)
            obj.Rearms = obj.Rearms+1;
            tf = ~obj.FailRearm;
        end
        function startNow(obj)
            assert(~obj.FailStart, 'Test:Start', 'Fake software trigger failure.');
            obj.Starts = obj.Starts+1;
            obj.EnabledHistory(end+1) = obj.Enables(end);
            if ~isempty(obj.OnStart); obj.OnStart(); end
        end
        function tf = hasFinished(obj)
            for g = 1:numel(obj.Groups)
                group = obj.Groups{g};
                if isvalid(group) && group.Running
                    for k = 1:numel(group.Counters)
                        task = group.Counters{k};
                        task.Pending = true;
                        if task.ReadyAfterPolls == 0
                            task.Ready = true;
                            task.Running = false;
                        end
                    end
                    group.Running = ~all(cellfun(@(c) c.Ready,group.Counters));
                end
            end
            tf = true;
        end
        function task = createMeasurement(obj,type,varargin)
            task = NewStripScanFakeTaggerTask(obj,type);
            if strcmp(type,'SynchronizedMeasurements')
                obj.GroupsCreated = obj.GroupsCreated+1;
                obj.Groups{end+1} = task;
            else
                proxy = varargin{1};
                task.Size = varargin{5};
                task.Channel = 1 + strcmp(varargin{2},'counts2');
                task.ReadyAfterPolls = obj.ReadyDelays(task.Channel);
                task.Group = proxy;
                proxy.Counters{end+1} = task;
                obj.CountersCreated = obj.CountersCreated+1;
            end
        end
        function value = getFence(obj)
            obj.Fences = obj.Fences+1;
            value = obj.Fences;
            if ~isempty(obj.OnFence); obj.OnFence(); end
        end
        function tf = waitForFence(~,~,~); tf = true; end
        function value = getOverflowsAndClear(~); value = 0; end
    end
end
