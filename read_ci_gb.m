function ci = read_ci_gb(csv_path, year_sel)
% 读取英国碳强度（gCO2/kWh），转成 kgCO2/kWh
if isfile(csv_path)
    T = readtable(csv_path);
    ci.grid = T.intensity_g_per_kWh/1000; % kg/kWh
else
    ci.grid = 0.25*ones(8760,1); % 占位常数
end
% 裁剪年份
ci.grid = ci.grid(1:8760);
end
