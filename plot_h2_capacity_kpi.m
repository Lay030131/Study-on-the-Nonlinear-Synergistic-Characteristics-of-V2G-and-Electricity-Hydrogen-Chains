function plot_h2_capacity_kpi()
% H2 容量倍率 对 协同增益 & ESA 循环次数 的影响（可按实际列名调整）

    T = readtable(fullfile('results','scan_h2_capacity.csv'));

    figure('Name','H2 capacity KPI','Position',[100 100 800 500]);

    yyaxis left;
    plot(T.alpha_h2, T.Delta, '-o', 'LineWidth',1.5,'MarkerSize',6);
    ylabel('\Delta = D - (B + C - A)');
    grid on;

    yyaxis right;
    plot(T.alpha_h2, T.cycle_esa, '--s', 'LineWidth',1.5,'MarkerSize',6);
    ylabel('cycle\_esa');

    xlabel('\alpha_{H2} (P2G/FC 容量倍率)');
    title('H2容量倍率对协同增益与ESA循环次数的影响');
    legend({'\Delta','ESA 循环次数'}, 'Location','best');
end
