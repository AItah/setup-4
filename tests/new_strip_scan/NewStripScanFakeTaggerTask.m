classdef NewStripScanFakeTaggerTask < handle
    properties
        Hardware
        Kind
        Size = 0
        Channel = 1
        Running = false
        Ready = false
        Pending = false
        ReadyAfterPolls = 0
        ReadyPolls = 0
        Group = []
        Counters = {}
    end
    methods
        function obj = NewStripScanFakeTaggerTask(hardware,kind)
            obj.Hardware = hardware; obj.Kind = kind;
        end
        function proxy = getTagger(obj); proxy = obj; end
        function start(obj)
            for k = 1:numel(obj.Counters)
                assert(~obj.Counters{k}.Ready, 'Counter was restarted without clearing its previous point.');
                obj.Counters{k}.Running = true;
            end
            obj.Running = true;
            obj.Hardware.GroupStarts = obj.Hardware.GroupStarts+1;
        end
        function stop(obj)
            obj.Running = false;
            obj.Hardware.GroupStops = obj.Hardware.GroupStops+1;
        end
        function clear(obj)
            assert(~obj.Running, 'A finite batch was reset before completion.');
            obj.Hardware.GroupClears = obj.Hardware.GroupClears+1;
            obj.Ready = false;
            for k = 1:numel(obj.Counters)
                obj.Counters{k}.Ready = false;
                obj.Counters{k}.Pending = false;
                obj.Counters{k}.ReadyPolls = 0;
            end
        end
        function tf = ready(obj)
            if obj.Pending && ~obj.Ready
                obj.ReadyPolls = obj.ReadyPolls+1;
                if obj.ReadyPolls > obj.ReadyAfterPolls
                    obj.Ready = true; obj.Running = false;
                    obj.Group.Running = ~all(cellfun(@(c) c.Ready,obj.Group.Counters));
                end
            end
            tf = obj.Ready;
        end
        function data = getData(obj)
            assert(obj.Ready, 'Read before counter completion.');
            data = ones(obj.Size,1)*obj.Channel*obj.Hardware.Starts;
        end
        function widths = getBinWidths(obj); widths = obj.Hardware.ActiveWidths*1000; end
        function delete(obj); obj.Hardware.Deleted = obj.Hardware.Deleted+1; end
    end
end
