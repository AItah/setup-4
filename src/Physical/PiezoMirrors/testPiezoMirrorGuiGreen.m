function ok = testPiezoMirrorGuiGreen()
% testPiezoMirrorGuiGreen - the mirror GUI for the GREEN mirrors (dummy
% KIM101s, no camera, no hardware): opened for 'green'; and when a
% connection for 'sted' only is already open, it offers to reconnect with
% both (Yes: green appears, the STED counters are kept; Cancel: unchanged).

nFail = 0; nPass = 0;
tmp = tempname; mkdir(tmp);
PiezoMirrors.close();
cleanup = onCleanup(@() PiezoMirrors.close());

cfg.positionFile = fullfile(tmp, 'pos.json');
cfg.controllers = {struct('nickname', 'sted', 'serial', 'simSted', 'dummy', true, 'stepRate', 2000), ...
                   struct('nickname', 'green', 'serial', 'simGreen', 'dummy', true, 'stepRate', 2000)};
cfg.mirrors = { ...
    struct('name', 'green1', 'group', 'green', 'controller', 'green', 'channels', [1 2]), ...
    struct('name', 'green2', 'group', 'green', 'controller', 'green', 'channels', [3 4]), ...
    struct('name', 'sted1', 'group', 'sted', 'controller', 'sted', 'channels', [1 2]), ...
    struct('name', 'sted2', 'group', 'sted', 'controller', 'sted', 'channels', [3 4])};

% 1. no connection yet: the GUI for 'green' shows (and moves) only green
g = PiezoMirrorGui(cfg, 'green', tmp, false);
check(isequal(sort(mirrorNames()), {'green1', 'green2'}), sprintf('opened for green: %s', ...
    strjoin(mirrorNames(), ', ')));
g.moveBy([0 30]);
waitIdle(g);
check(isequal(PiezoMirrors.get('green1').getPosition(), [0 30]), sprintf('green1 moved by the GUI: %s', ...
    mat2str(PiezoMirrors.get('green1').getPosition())));
g.close(); delete(g);
PiezoMirrors.close();

% 2. a connection for 'sted' only is open; the GUI for 'green' offers to reconnect: Yes
PiezoMirrors.init(cfg, 'sted');
PiezoMirrors.get('sted1').moveBy([100 -40]);
pause(0.3);
g = PiezoMirrorGui(cfg, 'green', tmp, false, true);
names = mirrorNames();
check(all(ismember({'sted1', 'sted2', 'green1', 'green2'}, names)), sprintf('reconnected with both: %s', ...
    strjoin(names, ', ')));
p = PiezoMirrors.get('sted1').getPosition();
check(isequal(p, [100 -40]), sprintf('the STED counters kept through the reconnect: sted1 %s', mat2str(p)));
g.close(); delete(g);
PiezoMirrors.close();

% 3. the same, answer Cancel: the open connection stays as it was
PiezoMirrors.init(cfg, 'sted');
g = PiezoMirrorGui(cfg, 'green', tmp, false, false);
check(isequal(sort(mirrorNames()), {'sted1', 'sted2'}), sprintf('Cancel: unchanged (%s)', ...
    strjoin(mirrorNames(), ', ')));
g.close(); delete(g);

fprintf('\ntestPiezoMirrorGuiGreen: %d passed, %d failed\n', nPass, nFail);
ok = nFail == 0;

    function n = mirrorNames()
        inst = PiezoMirrors.getInstanceIfExists();
        if isempty(inst), n = {}; return; end
        n = cellfun(@(m) char(m.name), inst.mirrors, 'UniformOutput', false);
    end

    function check(cond, msg)
        if cond
            nPass = nPass + 1; fprintf('  ok    %s\n', msg);
        else
            nFail = nFail + 1; fprintf('  FAIL  %s\n', msg);
        end
    end
end

function waitIdle(g)
t0 = tic;
while ~isempty(g.moving) && toc(t0) < 5
    pause(0.05); drawnow;
end
end
