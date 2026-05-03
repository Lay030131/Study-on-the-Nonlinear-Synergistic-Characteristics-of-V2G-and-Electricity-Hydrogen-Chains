function [ledger, kpis] = follower_dispatch_milp(prices, params, ~)
% MILP 出清：同一时段只能买或卖（二选一），杜绝套利
% 目标：购电-售电 + 碳成本 + 操作/退化成本 + 轻手续费

% -------- 读取数据（自适应字段名）--------
opsd = params.opsd;
T    = numel(prices.ks_e);

load_d = try_get(opsd, {'load','demand','load_actual'}, T);
pv     = try_get(opsd, {'solar','solar_generation','P_pv'}, T);
wind   = try_get(opsd, {'wind','wind_generation','P_wind'}, T);

% 碳强度（kg/kWh）
if isfield(params,'ci') && isfield(params.ci,'grid') && ~isempty(params.ci.grid)
    CI = params.ci.grid(:);
else
    CI = 0.25 * ones(T,1);
end
CI = CI(1:T);

% -------- 价格向量（保证列向量）--------
ks_e = prices.ks_e(:); ks_e = ks_e(1:T);
rb_e = prices.rb_e(:); rb_e = rb_e(1:T);

pc = prices.pc;
if isempty(pc)
    pc = zeros(T,1);
elseif isscalar(pc)
    pc = repmat(pc, T, 1);
else
    pc = pc(:); pc = pc(1:T);
end

% -------- 设备参数（若缺失给默认值）--------
P = struct();
P.eta_ch  = get_default(params,'eta_ch',0.95);
P.eta_dis = get_default(params,'eta_dis',0.95);
P.eta_p2g = get_default(params,'eta_p2g',0.70);
P.eta_fc  = get_default(params,'eta_fc',0.50);

P.E_esa    = get_default(params,'E_esa',2.0);
P.P_esa    = get_default(params,'P_esa',1.0);
P.SOC0_esa = get_default(params,'SOC0_esa',0.5);

P.E_eva    = get_default(params,'E_eva',2.0);
P.P_eva    = get_default(params,'P_eva',1.0);
P.SOC0_eva = get_default(params,'SOC0_eva',0.5);
P.deg_cost_eva = get_default(params,'deg_cost_eva',0.02);

P.P_p2g = get_default(params,'P_p2g',0.8);
P.P_fc  = get_default(params,'P_fc',0.8);

% -------- 变量定义 --------
% gb, gs: 买电/卖电（同一时段互斥）
% chE, disE, SOCe: 储能充/放电与SOC
% chV, disV, SOCv: EV充/放电与SOC
% p2g, fc: 氢链功率
nvars = 0;
ix = struct();

ix.gb   = (nvars+1:nvars+T)'; nvars=nvars+T;
ix.gs   = (nvars+1:nvars+T)'; nvars=nvars+T;

ix.chE  = (nvars+1:nvars+T)'; nvars=nvars+T;
ix.disE = (nvars+1:nvars+T)'; nvars=nvars+T;
ix.SOCe = (nvars+1:nvars+T)'; nvars=nvars+T;

ix.chV  = (nvars+1:nvars+T)'; nvars=nvars+T;
ix.disV = (nvars+1:nvars+T)'; nvars=nvars+T;
ix.SOCv = (nvars+1:nvars+T)'; nvars=nvars+T;

ix.p2g  = (nvars+1:nvars+T)'; nvars=nvars+T;
ix.fc   = (nvars+1:nvars+T)'; nvars=nvars+T;

% 二进制互斥变量：y(t)=1 表示买电，0 表示卖电（或不交易）
ix.y    = (nvars+1:nvars+T)'; nvars=nvars+T;

% -------- 目标函数 --------
c = zeros(nvars,1);
c(ix.gb)   = ks_e;               % 购电
c(ix.gs)   = -rb_e;              % 售电收益（负号）
c(ix.gb)   = c(ix.gb) + (pc .* CI);  % 碳成本按购电计（加到购电系数上）
c(ix.p2g)  = 0.02;               % P2G O&M
c(ix.fc)   = 0.03;               % FC O&M
c(ix.disV) = c(ix.disV) + P.deg_cost_eva; % EV放电退化成本

% beta_carbon（外部权重）
if isfield(params,'beta_carbon')
    beta_carbon = params.beta_carbon;
else
    beta_carbon = 1.0;
end
% 将 beta_carbon 作用到碳项（已在 c(ix.gb) 加了 pc*CI，因此整体乘 beta）
c(ix.gb) = ks_e + beta_carbon * (pc .* CI);
c(ix.gs) = -rb_e;

% -------- 约束：上下界 --------
lb = zeros(nvars,1);
ub = inf(nvars,1);

% gb/gs 上限（给个大M）
Mgrid = 1e4;
ub(ix.gb) = Mgrid;
ub(ix.gs) = Mgrid;

% 储能
ub(ix.chE)  = P.P_esa;
ub(ix.disE) = P.P_esa;
lb(ix.SOCe) = 0; ub(ix.SOCe) = 1;

% EV
ub(ix.chV)  = P.P_eva;
ub(ix.disV) = P.P_eva;
lb(ix.SOCv) = 0; ub(ix.SOCv) = 1;

% 氢链
ub(ix.p2g) = P.P_p2g;
ub(ix.fc)  = P.P_fc;

% 二进制 y
lb(ix.y) = 0; ub(ix.y) = 1;

% -------- 约束：互斥（同一时段只能买或卖）--------
% gb(t) <= M*y(t)
% gs(t) <= M*(1-y(t))  => gs + M*y <= M
A = zeros(2*T, nvars);
b = zeros(2*T, 1);

% gb - M*y <= 0
for t = 1:T
    A(t, ix.gb(t)) = 1;
    A(t, ix.y(t))  = -Mgrid;
    b(t) = 0;
end

% gs + M*y <= M
for t = 1:T
    A(T+t, ix.gs(t)) = 1;
    A(T+t, ix.y(t))  = Mgrid;
    b(T+t) = Mgrid;
end

% -------- 约束：功率平衡（等式）--------
% gb - gs + pv + wind + disE*eta_dis + disV + fc*eta_fc
%   - chE/eta_ch - chV - p2g - load = 0
Aeq = zeros(T + (T-1)*2 + (T-1)*2 + 2, nvars);
beq = zeros(size(Aeq,1),1);

row = 0;

% 平衡
for t = 1:T
    row = row + 1;
    Aeq(row, ix.gb(t))   = 1;
    Aeq(row, ix.gs(t))   = -1;
    Aeq(row, ix.disE(t)) = P.eta_dis;
    Aeq(row, ix.disV(t)) = 1;
    Aeq(row, ix.fc(t))   = P.eta_fc;
    Aeq(row, ix.chE(t))  = -1 / P.eta_ch;
    Aeq(row, ix.chV(t))  = -1;
    Aeq(row, ix.p2g(t))  = -1;
    beq(row) = load_d(t) - pv(t) - wind(t);
end

% -------- 约束：SOC 动力学 --------
% SOCe(t+1) = SOCe(t) + (chE*eta_ch - disE/eta_dis)/E
for t = 1:(T-1)
    row = row + 1;
    Aeq(row, ix.SOCe(t+1)) = 1;
    Aeq(row, ix.SOCe(t))   = -1;
    Aeq(row, ix.chE(t))    = -P.eta_ch / P.E_esa;
    Aeq(row, ix.disE(t))   = (1/P.eta_dis) / P.E_esa;
end
% 初始 SOCe(1) = SOC0
row = row + 1;
Aeq(row, ix.SOCe(1)) = 1;
beq(row) = P.SOC0_esa;

% SOCv
for t = 1:(T-1)
    row = row + 1;
    Aeq(row, ix.SOCv(t+1)) = 1;
    Aeq(row, ix.SOCv(t))   = -1;
    Aeq(row, ix.chV(t))    = -1 / P.E_eva;
    Aeq(row, ix.disV(t))   =  1 / P.E_eva;
end
% 初始 SOCv(1) = SOC0
row = row + 1;
Aeq(row, ix.SOCv(1)) = 1;
beq(row) = P.SOC0_eva;

% -------- 变量类型：y 为整数 --------
intcon = ix.y;

% -------- 求解 --------
opts = optimoptions('intlinprog', ...
    'Display','off', ...
    'MaxTime', 30, ...
    'MaxNodes', 5e4, ...
    'TolGapRel', 1e-4);

[x, ~, exitflag] = intlinprog(c, intcon, A, b, Aeq, beq, lb, ub, [], opts);

% -------- 结果处理 --------
if exitflag <= 0 || isempty(x)
    ledger = table();
    kpis.energy_balance_err = NaN;
    kpis.grid_cost   = NaN;
    kpis.carbon_cost = NaN;
    kpis.agent_om    = NaN;
    kpis.system_cost_total = 1e6;
    return;
end

% 解析变量
gb     = x(ix.gb);     gs     = x(ix.gs);
chE    = x(ix.chE);    disE   = x(ix.disE);    SOCe = x(ix.SOCe);
chV    = x(ix.chV);    disV   = x(ix.disV);    SOCv = x(ix.SOCv);
p2g    = x(ix.p2g);    fc     = x(ix.fc);

% 平衡校验
bal = gb - gs + pv + wind + disE*P.eta_dis + disV + fc*P.eta_fc ...
      - chE/P.eta_ch - chV - p2g - load_d;

% 成本拆分（与目标一致）
grid_cost   = sum(gb .* ks_e) - sum(gs .* rb_e);
carbon_cost = sum(gb .* (pc .* CI));
agent_om    = sum(p2g)*0.02 + sum(fc)*0.03 + sum(disV)*P.deg_cost_eva;
system_cost_total = grid_cost + beta_carbon * carbon_cost + agent_om;

% ===== 新增一些系统绩效指标 =====

% 1) 可再生出力与“消纳率”近似
E_renew = sum(pv + wind);     % 一周内总风光发电量
E_grid  = sum(gb);            % 一周内从大电网购电量
renew_ratio = E_renew / (E_renew + E_grid + eps);

% 2) 电网功率峰谷差
net_grid = gb - gs;
peak_valley = max(net_grid) - min(net_grid);

% 3) SOC 摆幅
soc_esa_range = max(SOCe) - min(SOCe);
soc_eva_range = max(SOCv) - min(SOCv);

% 4) 周转量 proxy（“循环次数”）
if P.E_esa > 0
    cycle_esa = 0.5 * sum(chE + disE) / P.E_esa;
else
    cycle_esa = 0;
end
if P.E_eva > 0
    cycle_eva = 0.5 * sum(chV + disV) / P.E_eva;
else
    cycle_eva = 0;
end

% ====== ledger（给你查数/画图/论文出图） ======
% 派生量（用于机理图 & 校验）
net_grid  = gb - gs;             % 净购电(+)/上网(-)
renew_gen = pv + wind;           % 风光原始出力
curtail   = zeros(T,1);          % 若未来引入弃电变量，可在此替换为真实弃电

% 分项时序成本（便于成本分解/瀑布图）
grid_cost_t   = gb .* ks_e - gs .* rb_e;
carbon_cost_t = gb .* (pc .* CI);
om_cost_t     = 0.02*p2g + 0.03*fc + P.deg_cost_eva*disV;
carbon_kg_t   = gb .* CI;

ledger = table( ...
    (1:T)', load_d, pv, wind, renew_gen, curtail, ...
    gb, gs, net_grid, ...
    chE, disE, SOCe, ...
    chV, disV, SOCv, ...
    p2g, fc, ...
    ks_e, rb_e, pc, CI, ...
    grid_cost_t, carbon_cost_t, om_cost_t, carbon_kg_t, ...
    bal, ...
    'VariableNames', {'t','load','pv','wind','renew_gen','curtail', ...
                      'gb','gs','net_grid', ...
                      'chE','disE','SOCe', ...
                      'chV','disV','SOCv', ...
                      'p2g','fc', ...
                      'ks_e','rb_e','pc','CI', ...
                      'grid_cost_t','carbon_cost_t','om_cost_t','carbon_kg_t', ...
                      'bal_resid'} );

% ====== kpis ======
kpis.energy_balance_err = norm(bal,1);
kpis.grid_cost          = grid_cost;
kpis.carbon_cost        = carbon_cost;
kpis.agent_om           = agent_om;
kpis.system_cost_total  = system_cost_total;

kpis.beta_carbon        = beta_carbon;

kpis.renew_ratio        = renew_ratio;
kpis.peak_valley_grid   = peak_valley;
kpis.soc_esa_range      = soc_esa_range;
kpis.soc_eva_range      = soc_eva_range;
kpis.cycle_esa          = cycle_esa;
kpis.cycle_eva          = cycle_eva;

% 进一步的解释型 KPI（用于增强实验图）
kpis.max_ramp_grid      = max(abs(diff(net_grid)));
kpis.export_ratio       = mean(net_grid < 0);
kpis.grid_import_peak   = max(net_grid);
kpis.grid_import_p95    = prctile(net_grid, 95);
kpis.p2g_energy         = sum(p2g);
kpis.fc_energy          = sum(fc);
kpis.carbon_kg_total    = sum(carbon_kg_t);

end % ====== follower_dispatch_milp ======

% ---------- 工具：取列名的一致化 ----------
function v = try_get(S, names, T)
v = [];
for i = 1:numel(names)
    if isfield(S, names{i})
        v = S.(names{i})(:);
        break;
    end
end
if isempty(v), v = zeros(T,1); else, v = v(1:T); end
end

function val = get_default(S, field, default_val)
if isfield(S, field), val = S.(field);
else, val = default_val; end
end
