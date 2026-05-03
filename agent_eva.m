function [eva, om_cost] = agent_eva(prices, p, mode)
% EV/V2G agent (linear) —— 决策 p_ch, p_dis, soc
% prices: struct(ks_e, rb_e)  均为 T×1
% p: 参数 struct:
%   Pmax, Ecap, eta_ch, eta_dis, SOCmin, SOCmax, soc0 (0~1), deg_cost ($/kWh),
%   avail(T×1, 0~1)
% 返回:
%   eva.p_ch, eva.p_dis, eva.soc (均 T×1)
%   om_cost: 退化/运维成本（用于系统成本中，不含能量结算，避免重复计费）

if nargin<3, mode='fast'; end
ks = prices.ks_e(:);
rb = prices.rb_e(:);
T  = numel(ks);

% 变量顺序: x = [p_ch(1:T); p_dis(1:T); soc(1:T)]
nvar = 3*T;

% 上界（充放功率按可用率缩放）
Pch_max  = (p.Pmax * ones(T,1)) .* p.avail(:);
Pdis_max = (p.Pmax * ones(T,1)) .* p.avail(:);

lb = zeros(nvar,1);
ub = [Pch_max; Pdis_max; p.SOCmax*p.Ecap*ones(T,1)];

% SOC 动力学: soc(t) - soc(t-1) - η_ch*p_ch(t) + (1/η_dis)*p_dis(t) = 0
Aeq = sparse(T, nvar); beq = zeros(T,1);
for t = 1:T
    % soc(t)
    Aeq(t, 2*T + t) = 1;
    % - soc(t-1)
    if t>1, Aeq(t, 2*T + (t-1)) = -1; else, beq(t) = beq(t) + p.soc0*p.Ecap; end
    % - η_ch * p_ch(t)
    Aeq(t, t) = -p.eta_ch;
    % + (1/η_dis) * p_dis(t)
    Aeq(t, T + t) = 1/p.eta_dis;
end

% SOC 下界
A = sparse(2*T, nvar); b = zeros(2*T,1);
% soc >= SOCmin*Ecap  →  -soc ≤ -SOCmin*Ecap
A(1:T, 2*T+1:3*T) = -speye(T);
b(1:T) = -p.SOCmin*p.Ecap;
% p_ch ≤ Pch_max, p_dis ≤ Pdis_max 已在 ub 中，不再写不等式

% 目标：min ks*p_ch - rb*p_dis + deg_cost*(p_ch+p_dis)
f = zeros(nvar,1);
f(1:T)     = ks + p.deg_cost;
f(T+1:2*T) = -rb + p.deg_cost;

opts = optimoptions('linprog','Display','off');
[x, ~, exitflag] = linprog(f, A, b, Aeq, beq, lb, ub, opts);

% 失败兜底
if exitflag<=0 || any(~isfinite(x))
    eva.p_ch = zeros(T,1); eva.p_dis = zeros(T,1); eva.soc = p.soc0*p.Ecap*ones(T,1);
    om_cost  = 1e6;  % 适度罚值（非系统总罚值）
    return;
end

eva.p_ch  = x(1:T);
eva.p_dis = x(T+1:2*T);
eva.soc   = x(2*T+1:3*T);
om_cost   = p.deg_cost * sum(eva.p_ch + eva.p_dis);
end
