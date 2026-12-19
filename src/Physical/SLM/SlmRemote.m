classdef SlmRemote < handle
    % SlmRemote - talks to the SLM-control app through its MATLAB command port
    % (start the app with slm_remote_launcher.py, then Connect SLM in the app).
    %
    %   s = SlmRemote();                 % 127.0.0.1, port 5560
    %   [xy, slot, connected] = s.getOffsets();     % the vortex offsets now (mm)
    %   s.setOffsets(0.35, -1.40);       % returns once the SLM shows the new mask
    %   delete(s);
    %
    % The app builds the mask from its Vortex Generator settings (wavelength,
    % calibration, steering, Zernike) with these offsets, writes it to the slot
    % and displays it, the same way its own Donut Optimization does.

    properties (SetAccess = private)
        host = '127.0.0.1'
        port = 5560
        client = []
    end

    methods
        function obj = SlmRemote(port, host)
            if nargin >= 1 && ~isempty(port), obj.port = port; end
            if nargin >= 2 && ~isempty(host), obj.host = host; end
            try
                obj.client = tcpclient(obj.host, obj.port, 'Timeout', 20, 'ConnectTimeout', 5);
            catch e
                error('SlmRemote:connect', ['Could not reach the SLM app on %s:%d (%s).\n' ...
                    'Start it with slm_remote_launcher.py (not main.py), then press Connect SLM in it.'], ...
                    obj.host, obj.port, e.message);
            end
            configureTerminator(obj.client, 'LF');
            obj.ask('PING');
        end

        function [xy, slot, connected] = getOffsets(obj)
            % the vortex offsets in the app's Vortex Generator now (mm)
            w = obj.ask('GET');
            v = str2double(w(1:min(4, end)));
            if numel(v) < 4 || any(isnan(v))
                error('SlmRemote:reply', 'Unexpected answer to GET: %s', strjoin(w, ' '));
            end
            xy = v(1:2); slot = v(3); connected = v(4) == 1;
        end

        function xy = setOffsets(obj, x, y, slot)
            % put a mask with these offsets (mm) on the SLM; returns when shown
            if nargin < 3 && numel(x) == 2, y = x(2); x = x(1); end
            cmd = sprintf('SET %.6f %.6f', x, y);
            if nargin >= 4 && ~isempty(slot), cmd = sprintf('%s %d', cmd, round(slot)); end
            w = obj.ask(cmd);
            v = str2double(w(1:min(2, end)));
            if numel(v) < 2 || any(isnan(v))
                error('SlmRemote:reply', 'Unexpected answer to SET: %s', strjoin(w, ' '));
            end
            xy = v(1:2);
        end

        function delete(obj)
            obj.client = [];        % closes the connection
        end
    end

    methods (Access = private)
        function words = ask(obj, cmd)
            % one command, one answer line; ERR answers become errors
            flush(obj.client);
            writeline(obj.client, cmd);
            line = readline(obj.client);
            if isempty(line)
                error('SlmRemote:timeout', 'No answer from the SLM app to "%s" within %g s.', ...
                    cmd, obj.client.Timeout);
            end
            line = strtrim(char(line));
            words = strsplit(line);
            if strcmp(words{1}, 'OK')
                words = words(2:end);
            elseif strcmp(words{1}, 'ERR')
                error('SlmRemote:app', 'SLM app: %s', strtrim(line(4:end)));
            else
                error('SlmRemote:reply', 'Unexpected answer to "%s": %s', cmd, line);
            end
        end
    end
end
