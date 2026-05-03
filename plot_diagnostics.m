function plot_diagnostics(prices, ledger)
% 典型周诊断图：价格信号、SOC、净网交互、供给/需求功率堆叠
T = numel(prices.ks_e);
t = 1:T;

figure('Name','Diagnostics','Color','w');
tiledlayout(5,1,'Padding','compact','TileSpacing','compact');

% (1) 价格
nexttile;
plot(t, prices.ks_e,'LineWidth',1.3); hold on;
plot(t, prices.rb_e,'LineWidth',1.3);
ylabel('Price (¥/kWh)'); legend('ks_e (buy)','rb_e (sell)','Location','best'); grid on;
title('Leader Prices');

% (2) SOC
nexttile;
plot(t, ledger.SOCe,'LineWidth',1.2); hold on;
plot(t, ledger.SOCv,'LineWidth',1.2);
ylabel('SOC'); legend('SOC ESA','SOC EVA','Location','best'); grid on;
title('State of Charge');

% (3) 净电网交换
nexttile;
if ismember('net_grid', ledger.Properties.VariableNames)
    plot(t, ledger.net_grid,'LineWidth',1.2);
else
    plot(t, ledger.gb - ledger.gs,'LineWidth',1.2);
end
grid on; ylabel('P_{grid}');
title('Net Grid Exchange (+import / -export)');

% (4) 供给侧堆叠
nexttile;
pv   = getcol(ledger,'pv',zeros(T,1));
wind = getcol(ledger,'wind',zeros(T,1));
disE = getcol(ledger,'disE',zeros(T,1));
disV = getcol(ledger,'disV',zeros(T,1));
fc   = getcol(ledger,'fc',zeros(T,1));
gb   = getcol(ledger,'gb',zeros(T,1));

supply = [pv, wind, disE, disV, fc, gb];
area(t, supply); grid on;
ylabel('Supply'); title('Power Balance: Supply Stack');
legend({'PV','Wind','ESA dis','EV dis','FC','Grid buy'},'Location','eastoutside');

% (5) 需求侧堆叠
nexttile;
load_d = getcol(ledger,'load',zeros(T,1));
chE    = getcol(ledger,'chE',zeros(T,1));
chV    = getcol(ledger,'chV',zeros(T,1));
p2g    = getcol(ledger,'p2g',zeros(T,1));
gs     = getcol(ledger,'gs',zeros(T,1));

demand = [load_d, chE, chV, p2g, gs];
area(t, demand); grid on;
ylabel('Demand'); xlabel('hour');
title('Power Balance: Demand / Flexible Loads / Export');
legend({'Load','ESA ch','EV ch','P2G','Grid sell'},'Location','eastoutside');

end

function v = getcol(tbl, name, default)
if istable(tbl) && ismember(name, tbl.Properties.VariableNames)
    v = tbl.(name);
else
    v = default;
end
end
