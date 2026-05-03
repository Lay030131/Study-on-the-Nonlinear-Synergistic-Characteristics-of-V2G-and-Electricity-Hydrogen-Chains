function [x_opt, trace, ga_trace] = leader_ga(p0, params)
% GA for leader pricing: decision x = [ks_e, ks_h, ks_c, rb_e, rb_h, pc] over T
% OutputFcn: ga_history_output.m(每代记录最优目标值)

% ---------- 维度 ----------
T  = numel(p0.ks_e);
nV = 6*T;

% ---------- 决策上下界 ----------
lb_ks = 0.00;  ub_ks = 0.60;
lb_rb = 0.00;  ub_rb = 0.50;
lb_pc = 0.00;  ub_pc = 0.05;

lb = [lb_ks*ones(T,1);  0.01*ones(T,1); 0.05*ones(T,1); ...
      lb_rb*ones(T,1);  0.01*ones(T,1); lb_pc*ones(T,1)];

ub = [ub_ks*ones(T,1); 0.20*ones(T,1); 0.20*ones(T,1); ...
      ub_rb*ones(T,1); 0.20*ones(T,1); ub_pc*ones(T,1)];

% ---------- GA 参数 ----------
opt = optimoptions('ga', ...
    'Display','iter', ...
    'PopulationSize', 60, ...
    'MaxGenerations', 40, ...
    'EliteCount', 4, ...
    'CrossoverFraction', 0.8, ...
    'FunctionTolerance', 1e-4, ...
    'UseParallel', false, ...
    'OutputFcn', @ga_history_output);

fitness = @(x) leader_obj(x, params);

% ---------- 全局变量初始化 ----------
global GA_GEN_HISTORY
GA_GEN_HISTORY = [];

% ---------- 运行 GA ----------
[x_opt, ~] = ga(fitness, nV, [],[],[],[], lb, ub, [], opt);

% 从全局变量读取收敛历史
ga_trace = GA_GEN_HISTORY;
trace.fvals = ga_trace;

% ---- 内部适应度函数 ----
function f = leader_obj(x, params)
PENALTY_BIG = 1e10;
n = numel(x);
if mod(n,6)~=0, f = PENALTY_BIG; return; end
T = n/6;

ks_e = x(1:T);          ks_h = x(T+1:2*T);        ks_c = x(2*T+1:3*T);
rb_e = x(3*T+1:4*T);    rb_h = x(4*T+1:5*T);      pc   = x(5*T+1:6*T);

prices = struct('ks_e',ks_e(:),'ks_h',ks_h(:),'ks_c',ks_c(:), ...
                'rb_e',rb_e(:),'rb_h',rb_h(:),'pc',pc(:));

try
    [~, kpis] = follower_dispatch_milp(prices, params);

    if ~isfield(kpis,'system_cost_total') || ~isfinite(kpis.system_cost_total)
        f = PENALTY_BIG; return;
    end

    f = kpis.system_cost_total;

    % 软罚:售电价 <= 购电价 - ε
    eps_margin = 0.01;
    viol = prices.rb_e - (prices.ks_e - eps_margin);
    f = f + 1e5 * sum(max(viol, 0));

    % 价格平滑 TV 正则
    tv = sum(abs(diff(prices.ks_e)));
    f = f + 50 * tv;

    if ~isscalar(f) || ~isfinite(f)
        f = PENALTY_BIG;
    end

catch
    f = PENALTY_BIG;
end
end
end
