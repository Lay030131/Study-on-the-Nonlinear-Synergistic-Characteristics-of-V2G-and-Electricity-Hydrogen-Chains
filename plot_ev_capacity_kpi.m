function plot_ev_capacity_kpi()
% EV 容量倍率 对 协同增益 & EV 循环次数 的影响

    T = readtable(fullfile('results','scan_eva_capacity.csv'));

    figure('Name','EV capacity KPI','Position',[100 100 800 500]);

    yyaxis left;
    plot(T.alpha_ev, T.Delta, '-o', 'LineWidth',1.5, 'MarkerSize',6);
    ylabel('\Delta = D - (B + C - A)');
    grid on;

    yyaxis right;
    plot(T.alpha_ev, T.cycle_eva, '--s', 'LineWidth',1.5, 'MarkerSize',6);
    ylabel('cycle\_eva');

    xlabel('\alpha_{EV} (EV 容量倍率)');
    title('EV容量倍率对协同增益与EV循环次数的影响');
    legend({'\Delta','EV 循环次数'}, 'Location','best');
end
