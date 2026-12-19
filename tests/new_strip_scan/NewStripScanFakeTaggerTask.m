classdef NewStripScanFakeTaggerTask < handle
    properties
        Hardware
        Kind
        Size = 0
        Channel = 1
        Running = false
        Ready = false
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
            end
            obj.Running = true;
        end
        function stop(obj); obj.Running = false; end
        function clear(obj)
            obj.Ready = false;
            for k = 1:numel(obj.Counters); obj.Counters{k}.Ready = false; end
        end
        function tf = ready(obj); tf = obj.Ready; end
        function data = getData(obj)
            assert(obj.Ready, 'Read before counter completion.');
            data = ones(obj.Size,1)*obj.Channel*obj.Hardware.Starts;
        end
        function widths = getBinWidths(obj); widths = obj.Hardware.ActiveWidths*1000; end
        function delete(obj); obj.Hardware.Deleted = obj.Hardware.Deleted+1; end
    end
end
