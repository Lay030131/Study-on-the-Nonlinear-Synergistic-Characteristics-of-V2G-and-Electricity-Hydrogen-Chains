function [eoa, om_cost] = agent_eoa(prices, p, mode)
% 氢能链 agent（线性）：p_elec, p_fc, h2_stock
% prices: struct(ks_e, rb_e)
% p: 参数 struct:
%   P_elec_max, P_fc_max, H2cap, h2_0 (kWh-H2 等价),
%   eta_elec, eta_fc, om_elec($/kWh), om_fc($/kWh)
% 返回 eoa.p_elec, eoa.p_fc, eoa.h2

if nargin<3, mode='fast'; end
ks = prices.ks_e(:);
rb = prices.rb_e(:);
T  = numel(ks);

% 变量顺序：x = [p_elec(1:T); p_fc(1:T); h2(1:T)]
nvar = 3*T;

lb = zeros(nvar,1);
ub = [p.P_elec_max*ones(T,1); p.P_fc_max*ones(T,1); p.H2cap*ones(T,1)];

% 氢库存动态：h2(t) - h2(t-1) - η_elec*p_elec + (1/η_fc)*p_fc = 0
Aeq = sparse(T, nvar); beq = zeros(T,1);
for t=1:T
    Aeq(t, 2*T + t) = 1;          % h2(t)
    if t>1, Aeq(t, 2*T + (t-1)) = -1; else, beq(t) = beq(t) + p.h2_0; end
    Aeq(t, t)       = -p.eta_elec;   % - η_elec * p_elec
    Aeq(t, T + t)   =  1/p.eta_fc;   % + (1/η_fc) * p_fc
end

% H2 库存下界 ≥0
A = sparse(T, nvar); b = zeros(T,1);
A(:, 2*T+1:3*T) = -speye(T);  % -h2 ≤ 0

% 目标：min ks*p_elec - rb*p_fc + O&M
f = zeros(nvar,1);
f(1:T)     = ks + p.om_elec;
f(T+1:2*T) = -rb + p.om_fc;

opts = optimoptions('linprog','Display','off');
[x, ~, exitflag] = linprog(f, A, b, Aeq, beq, lb, ub, opts);

if exitflag<=0 || any(~isfinite(x))
    eoa.p_elec = zeros(T,1); eoa.p_fc = zeros(T,1); eoa.h2 = p.h2_0*ones(T,1);
    om_cost    = 1e6;
    return;
end

eoa.p_elec = x(1:T);
eoa.p_fc   = x(T+1:2*T);
eoa.h2     = x(2*T+1:3*T);
om_cost    = p.om_elec*sum(eoa.p_elec) + p.om_fc*sum(eoa.p_fc);
end
