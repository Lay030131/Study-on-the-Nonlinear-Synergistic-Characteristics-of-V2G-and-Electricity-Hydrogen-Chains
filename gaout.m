function [state,options,optchanged] = gaout(options,state,flag)
% 记录每代最优目标，便于画收敛曲线
optchanged = false;
if ~isfield(state,'UserData') || ~isfield(state.UserData,'trace')
    state.UserData.trace = [];
end
switch flag
    case 'iter'
        best = state.Best(state.Generation);
        state.UserData.trace(end+1) = best;
    case 'done'
        try
            assignin('base','ga_trace',state.UserData.trace);
        catch
        end
end
end
