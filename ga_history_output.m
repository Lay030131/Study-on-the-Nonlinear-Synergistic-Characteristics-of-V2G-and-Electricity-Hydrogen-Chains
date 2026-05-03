function [state, options, optchanged] = ga_history_output(options, state, flag)
% GA OutputFcn：每代记录最优目标值到全局变量 ga_gen_history
optchanged = false;
global GA_GEN_HISTORY

if strcmp(flag, 'init')
    GA_GEN_HISTORY = [];
elseif strcmp(flag, 'iter')
    best = state.Best(state.Generation);
    GA_GEN_HISTORY = [GA_GEN_HISTORY best];
elseif strcmp(flag, 'done')
    % done 时不做额外操作
end
end
