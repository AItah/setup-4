classdef NewStripScanFakePulseConfig
    properties
        fixDelays = true
    end
    methods
        function [on, off] = channelName2Delays(~, channel)
            on = 0; off = 0;
            if strcmp(channel,'greenLaser'); on = 0.45; off = 0.45; end
            if strcmp(channel,'STEDLaser'); on = 0.2; off = 0.22; end
        end
    end
end
