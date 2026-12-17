// Exterior door positions from the installed city maps (ENEX). Keys survive admin moves and deletions.
enum E_CITY_PROPERTY { cpKey[20], cpName[32], cpType, cpPrice, Float:cpX, Float:cpY, Float:cpZ }
static const gCityProperties[][E_CITY_PROPERTY] =
{
	{ "LS-h1", "", 1, 80000, 315.684, -1769.810, 4.629 },
	{ "LS-h2", "", 1, 80000, 893.617, -1636.300, 14.987 },
	{ "LS-h3", "", 5, 1200000, 1331.940, -633.096, 109.245 },
	{ "LS-h4", "", 1, 80000, 1684.740, -2099.000, 13.851 },
	{ "LS-h5", "", 1, 80000, 2111.230, -1279.710, 25.955 },
	{ "LS-h6", "", 1, 80000, 2483.380, -1996.190, 13.851 },
	{ "LS-FDBURG", "Burger Shot LS", 8, 42000, 811.982, -1616.020, 13.618 },
	{ "LS-FDCHICK", "Cluckin Bell LS", 8, 42000, 2419.950, -1509.800, 24.157 },
	{ "LS-FDPIZA", "Pizza Stack LS", 8, 40000, 2105.320, -1806.490, 13.694 },
	{ "LS-CLOTHGP", "Binco LS", 3, 35000, 1456.770, -1138.020, 24.287 },
	{ "LS-BAR1", "Клуб Alhambra", 10, 250000, 1836.900, -1681.750, 13.364 },
	{ "LS-AMMUN1", "Ammu-Nation LS", 4, 80000, 1368.350, -1279.060, 13.550 },
	{ "LS-X7_11S", "24/7 LS", 1, 40000, 1352.310, -1758.300, 13.515 },
	{ "SF-h1", "", 1, 80000, -2700.320, 820.308, 49.999 },
	{ "SF-h2", "", 1, 80000, -2454.440, -135.879, 26.222 },
	{ "SF-h3", "", 1, 80000, -2425.940, 337.870, 36.997 },
	{ "SF-h4", "", 1, 80000, -2213.540, 720.845, 49.426 },
	{ "SF-h5", "", 5, 500000, -2099.680, 897.485, 76.966 },
	{ "SF-h6", "", 5, 500000, -2027.730, -40.549, 38.826 },
	{ "SF-FDBURG", "Burger Shot SF", 8, 42000, -1912.270, 828.025, 35.562 },
	{ "SF-FDCHICK", "Cluckin Bell SF", 8, 42000, -1815.840, 618.678, 35.299 },
	{ "SF-FDPIZA", "Pizza Stack SF", 8, 40000, -1808.690, 945.863, 24.865 },
	{ "SF-CLOTHGP", "Binco SF", 3, 35000, -1883.200, 865.473, 35.260 },
	{ "SF-BAR1", "City Bar SF", 2, 30000, -2551.790, 193.778, 6.219 },
	{ "SF-AMMUN1", "Ammu-Nation SF", 4, 80000, -2625.850, 208.345, 4.989 },
	{ "LV-h1", "", 1, 80000, 929.122, 2006.430, 11.478 },
	{ "LV-h2", "", 1, 80000, 1274.280, 2522.470, 10.993 },
	{ "LV-h3", "", 1, 80000, 1408.050, 1897.080, 11.587 },
	{ "LV-h4", "", 4, 200000, 1965.110, 1622.540, 12.879 },
	{ "LV-h5", "", 4, 200000, 2226.030, 1837.920, 10.964 },
	{ "LV-h6", "", 4, 200000, 2238.990, 1285.050, 10.825 },
	{ "LV-FDBURG", "Burger Shot LV", 8, 42000, 2366.740, 2071.020, 10.822 },
	{ "LV-FDCHICK", "Cluckin Bell LV", 8, 42000, 2638.580, 1671.180, 11.023 },
	{ "LV-FDPIZA", "Pizza Stack LV", 8, 40000, 2638.580, 1849.970, 11.023 },
	{ "LV-CLOTHGP", "Binco LV", 3, 35000, 2572.070, 1904.830, 11.023 },
	{ "LV-BAR1", "City Bar LV", 2, 30000, 2507.440, 1242.310, 10.833 },
	{ "LV-X7_11S", "24/7 LV", 1, 40000, 2247.660, 2396.260, 10.822 },
	{ "sto-Willowfield", "СТО Willowfield", 7, 450000, 2636.800, -2039.000, 13.600 },
	{ "sto-Idlewood", "СТО Idlewood", 7, 450000, 2074.000, -1824.700, 13.550 },
	{ "sto-Santa Maria", "СТО Santa Maria", 7, 450000, 496.000, -1731.000, 10.750 },
	{ "sto-Ocean Flats", "СТО Ocean Flats", 7, 450000, -2713.000, 225.000, 4.450 },
	{ "sto-Doherty", "СТО Doherty", 7, 450000, -1897.000, 275.000, 41.050 },
	{ "sto-Juniper", "СТО Juniper", 7, 450000, -2433.000, 1031.000, 50.350 },
	{ "sto-Royal Casino", "СТО Royal Casino", 7, 450000, 2401.000, 1480.000, 10.820 },
	{ "sto-Redsands", "СТО Redsands", 7, 450000, 1965.000, 2170.000, 10.820 },
	{ "sto-Fort Carson", "СТО Fort Carson", 7, 450000, -92.000, 1109.000, 19.740 },
	{ "sto-Dillimore", "СТО Dillimore", 7, 450000, 727.000, -465.000, 16.000 },
	{ "sto-El Quebrados", "СТО El Quebrados", 7, 450000, -1413.000, 2594.000, 55.820 },
	{ "gas-Dillimore", "АЗС Dillimore", 6, 400000, 663.000, -566.000, 16.300 },
	{ "gas-Angel Pine", "АЗС Angel Pine", 6, 400000, -2236.000, -2560.000, 32.000 },
	{ "gas-Easter Basin", "АЗС Easter Basin", 6, 400000, -1668.000, 414.000, 7.200 },
	{ "gas-Fort Carson", "АЗС Fort Carson", 6, 400000, 78.000, 1218.000, 18.800 },
	{ "gas-LV South", "АЗС LV South", 6, 400000, 2123.000, 920.000, 10.800 },
	{ "gas-LV East", "АЗС LV East", 6, 400000, 2648.000, 1106.000, 10.800 },
	{ "b-206_1062", "Кафе Fort Carson", 8, 100000, -206.000, 1062.210, 19.830 },
	{ "b-181_1035", "24/7 Fort Carson", 1, 200000, -181.004, 1034.830, 19.830 },
	{ "b173_1177", "Cluckin Bell Fort Carson", 8, 100000, 172.727, 1176.680, 14.773 },
	{ "b243_-178", "Ammu-Nation Red County", 4, 600000, 242.668, -178.478, 1.621 },
	{ "b292_-195", "Кафе Red County", 8, 100000, 291.974, -195.463, 1.852 },
	{ "b1367_248", "Pizza Stack Red County", 8, 100000, 1367.270, 248.388, 19.623 },
	{ "b2333_62", "Ammu-Nation Red County", 4, 600000, 2333.430, 61.517, 26.734 },
	{ "b2333_75", "Pizza Stack Red County", 8, 100000, 2333.430, 75.049, 26.734 },
	{ "b203_-203", "Pizza Stack Red County", 8, 100000, 203.334, -202.532, 1.601 },
	{ "b-1942_2380", "Кафе Tierra Robada", 8, 100000, -1941.720, 2379.540, 49.701 },
	{ "b-1509_2611", "Ammu-Nation Tierra Robada", 4, 600000, -1508.890, 2610.800, 55.890 },
	{ "b-1214_1830", "Cluckin Bell Tierra Robada", 8, 100000, -1213.710, 1830.460, 41.934 },
	{ "b-2155_-2460", "Cluckin Bell Angel Pine", 8, 100000, -2155.030, -2460.280, 30.848 },
	{ "b-2094_-2465", "Ammu-Nation Angel Pine", 4, 600000, -2093.510, -2464.790, 30.640 },
	{ "b-1563_-2733", "24/7 Angel Pine", 1, 200000, -1562.630, -2732.980, 48.743 },
	{ "b2863_-1439", "Кафе LS", 8, 100000, 2863.230, -1439.440, 11.008 },
	{ "b2398_-1899", "Cluckin Bell LS", 8, 100000, 2397.830, -1898.650, 13.713 },
	{ "b387_-1818", "Кафе LS", 8, 100000, 386.918, -1817.790, 7.900 },
	{ "b1315_-898", "24/7 LS", 1, 200000, 1315.490, -897.843, 39.571 },
	{ "b1199_-918", "Burger Shot LS", 8, 100000, 1199.130, -918.071, 43.324 },
	{ "b929_-1353", "Cluckin Bell LS", 8, 100000, 928.525, -1352.770, 13.434 },
	{ "b-1700_1380", "Кафе SF", 8, 100000, -1700.010, 1380.490, 7.204 },
	{ "b-2270_-156", "Спортзал SF", 11, 50000, -2270.460, -155.957, 35.357 },
	{ "b-2672_258", "Cluckin Bell SF", 8, 100000, -2671.530, 258.344, 4.649 },
	{ "b-2337_-167", "Burger Shot SF", 8, 100000, -2336.950, -166.646, 35.357 },
	{ "b-2243_-88", "Бар SF", 2, 250000, -2242.690, -88.256, 35.358 },
	{ "b-2356_1008", "Burger Shot SF", 8, 100000, -2356.480, 1008.010, 50.904 },
	{ "b2019_1007", "Four Dragons LV", 5, 6000000, 2019.490, 1007.110, 10.821 },
	{ "b2160_943", "Ammu-Nation LV", 4, 600000, 2159.510, 943.329, 10.823 },
	{ "b2452_2065", "24/7 LV", 1, 200000, 2452.470, 2065.150, 10.847 },
	{ "b2473_2034", "Burger Shot LV", 8, 100000, 2472.680, 2033.880, 10.822 },
	{ "b2756_2477", "Pizza Stack LV", 8, 100000, 2756.010, 2477.050, 11.061 },
	{ "b2170_2796", "Burger Shot LV", 8, 100000, 2169.860, 2795.790, 10.895 },
	{ "b2441_2065", "Бар LV", 2, 250000, 2441.150, 2065.150, 10.847 },
	{ "b1158_2072", "Burger Shot LV", 8, 100000, 1158.430, 2072.020, 10.822 },
	{ "b2091_2224", "Магазин одежды LV", 3, 250000, 2090.580, 2224.200, 11.058 },
	{ "b1937_2307", "24/7 LV", 1, 200000, 1937.250, 2307.170, 10.822 },
	{ "b1969_2295", "Спортзал LV", 11, 50000, 1968.700, 2295.300, 16.495 },
	{ "home-422-2536", "", 1, 30000, 422.157, 2536.520, 10.009 },
	{ "home--369-1169", "", 1, 30000, -369.456, 1169.140, 20.398 },
	{ "home-794--506", "", 1, 30000, 794.884, -506.702, 18.124 },
	{ "home-2236-167", "", 1, 30000, 2236.530, 167.997, 28.196 },
	{ "home-206--112", "", 1, 30000, 206.802, -112.542, 4.982 },
	{ "home--1533-2656", "", 1, 30000, -1533.100, 2656.650, 56.275 },
	{ "home--1051-1549", "", 1, 30000, -1051.470, 1549.760, 33.496 },
	{ "home--2075--2312", "", 1, 30000, -2075.910, -2312.550, 31.131 },
	{ "home--1438--1544", "", 1, 30000, -1438.720, -1544.580, 101.713 },
	{ "home-2808--1175", "", 1, 200000, 2808.000, -1175.990, 25.774 },
	{ "home--2084-1160", "", 1, 200000, -2084.210, 1160.330, 50.242 },
	{ "home--2139-1189", "", 1, 200000, -2139.850, 1189.840, 55.763 },
	{ "home--2152-1250", "", 1, 200000, -2152.400, 1250.160, 25.950 },
	{ "home--1955-1190", "", 1, 200000, -1955.250, 1190.600, 45.453 },
	{ "home--1913-1252", "", 1, 200000, -1913.320, 1252.890, 19.537 },
	{ "home--1820-1116", "", 1, 200000, -1820.620, 1116.270, 46.543 },
	{ "home--1742-1174", "", 1, 200000, -1742.780, 1174.340, 25.158 },
	{ "home--2157-889", "", 1, 200000, -2157.200, 889.192, 80.025 },
	{ "home--2234-830", "", 1, 200000, -2234.160, 830.667, 54.514 },
	{ "home--2159-1048", "", 1, 200000, -2159.690, 1048.740, 80.030 },
	{ "home--2239-962", "", 1, 200000, -2239.220, 962.248, 66.654 },
	{ "home--2112-745", "", 1, 200000, -2112.580, 745.657, 69.582 },
	{ "home--2058-889", "", 1, 200000, -2058.970, 889.859, 61.914 },
	{ "home--2205-743", "", 1, 200000, -2205.270, 743.061, 50.474 },
	{ "home--2636-2351", "", 1, 200000, -2636.130, 2351.920, 8.598 },
	{ "home--2626-2359", "", 1, 200000, -2626.290, 2359.750, 9.006 },
	{ "home--2627-2309", "", 5, 1200000, -2627.090, 2309.930, 8.350 },
	{ "home--2627-2283", "", 4, 500000, -2627.090, 2283.330, 8.318 },
	{ "home--2591--95", "", 1, 200000, -2591.410, -95.538, 4.445 },
	{ "home--2591--158", "", 1, 200000, -2591.410, -158.542, 4.360 },
	{ "home--2558--79", "", 1, 200000, -2558.790, -79.623, 11.079 },
	{ "home--2541--145", "", 1, 200000, -2541.610, -145.321, 15.783 },
	{ "home--2514--170", "", 1, 200000, -2514.040, -170.797, 25.271 },
	{ "home--2449-921", "", 1, 200000, -2449.720, 921.163, 58.209 },
	{ "home--2447-820", "", 1, 200000, -2447.620, 820.771, 35.256 },
	{ "home--2372-692", "", 1, 200000, -2372.920, 692.687, 35.138 },
	{ "home--2338-579", "", 1, 200000, -2338.610, 579.323, 28.012 },
	{ "home--2321-819", "", 1, 200000, -2321.970, 819.509, 45.305 },
	{ "home--2401-869", "", 4, 500000, -2401.500, 869.344, 44.389 },
	{ "home--2401-930", "", 1, 200000, -2401.480, 930.783, 45.497 },
	{ "home--2569-795", "", 5, 1200000, -2569.100, 795.796, 49.982 },
	{ "home--2539-767", "", 5, 1200000, -2539.920, 767.238, 40.042 },
	{ "home--2684-819", "", 5, 1200000, -2684.770, 819.657, 50.033 },
	{ "home--2381-1281", "", 1, 200000, -2381.230, 1281.010, 23.185 },
	{ "home--2279-1148", "", 1, 200000, -2279.500, 1148.840, 62.075 },
	{ "home--2280-916", "", 1, 200000, -2280.550, 916.429, 66.685 },
	{ "home-2449-689", "", 4, 500000, 2449.170, 689.839, 11.471 },
	{ "home-2374-2167", "", 1, 200000, 2374.550, 2167.880, 10.847 },
	{ "home-2818-2140", "", 1, 200000, 2818.750, 2140.560, 14.713 }
};

stock bool:CityProperty_Exec(const query[])
{
	new DBResult:r = DB_ExecuteQuery(gDB, "%s", query);
	if (r == DBResult:0) return false;
	DB_FreeResultSet(r);
	return true;
}

stock CityProperties_Load(bool:houses)
{
	if (!CityProperty_Exec("CREATE TABLE IF NOT EXISTS city_property_seeds (seed TEXT PRIMARY KEY)")) return;
	if (!CityProperty_Exec("BEGIN IMMEDIATE")) return;
	new query[768], tableName[16], limit = houses ? MAX_HOUSES : MAX_BUSINESSES;
	if (houses) strcat(tableName, "houses");
	else strcat(tableName, "businesses");
	for (new i = 0; i < sizeof gCityProperties; i++)
	{
		if (houses != (gCityProperties[i][cpName][0] == 0)) continue;
		new DBResult:r = DB_ExecuteQuery(gDB, "SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM city_property_seeds WHERE seed='%q') AND (SELECT COUNT(*) FROM %s)<%d", gCityProperties[i][cpKey], tableName, limit);
		if (r == DBResult:0) { CityProperty_Exec("ROLLBACK"); return; }
		new pending = DB_GetRowCount(r);
		DB_FreeResultSet(r);
		if (!pending) continue;
		new Float:x = gCityProperties[i][cpX], Float:y = gCityProperties[i][cpY], Float:z = gCityProperties[i][cpZ];
		new t = gCityProperties[i][cpType], price = gCityProperties[i][cpPrice];
		if (houses)
			format(query, sizeof query, "INSERT INTO houses(price,x,y,z,ix,iy,iz,interior) SELECT %d,%f,%f,%f,%f,%f,%f,%d", price,x,y,z,gHouseIntPos[t-1][0],gHouseIntPos[t-1][1],gHouseIntPos[t-1][2],gHouseIntId[t-1]);
		else
			format(query, sizeof query, "INSERT INTO businesses(name,type,price,x,y,z) SELECT '%s',%d,%d,%f,%f,%f", gCityProperties[i][cpName],t,price,x,y,z);
		new guard[256];
		format(guard,sizeof guard," WHERE NOT EXISTS (SELECT 1 FROM %s WHERE oint=0 AND oworld=0 AND abs(x-(%f))<8 AND abs(y-(%f))<8 AND abs(z-(%f))<5)",tableName,x,y,z);
		strcat(query,guard);
		if (!CityProperty_Exec(query)) { CityProperty_Exec("ROLLBACK"); return; }
		format(query,sizeof query,"INSERT INTO city_property_seeds(seed) VALUES('%s')",gCityProperties[i][cpKey]);
		if (!CityProperty_Exec(query)) { CityProperty_Exec("ROLLBACK"); return; }
	}
	if (CityProperty_Exec("COMMIT")) return;
	CityProperty_Exec("ROLLBACK");
}

// Each group is applied once. Preserve moved and deleted points on restart.
stock WorldSeed_Load(group)
{
	if (!CityProperty_Exec("CREATE TABLE IF NOT EXISTS city_property_seeds (seed TEXT PRIMARY KEY)")) return;
	if (!CityProperty_Exec("BEGIN IMMEDIATE")) return;
	new query[512];
	format(query,sizeof query,"SELECT 1 FROM city_property_seeds WHERE seed='world1-%d'",group);
	new DBResult:r = DB_ExecuteQuery(gDB, query);
	if (r == DBResult:0) { CityProperty_Exec("ROLLBACK"); return; }
	new done = DB_GetRowCount(r);
	DB_FreeResultSet(r);
	if (done) { CityProperty_Exec("ROLLBACK"); return; }
	new bool:ok = true;
	switch (group)
	{
		case 1:
		{
			ok = CityProperty_Exec("INSERT INTO spawns(name,x,y,z,a) SELECT 'Unity Station',1743,-1862,13.58,0 WHERE NOT EXISTS(SELECT 1 FROM spawns WHERE abs(x-1743)<20 AND abs(y+1862)<20)");
			if (ok) ok = CityProperty_Exec("INSERT INTO spawns(name,x,y,z,a) SELECT 'Cranberry Station',-1985.7,137.8,27.69,90 WHERE NOT EXISTS(SELECT 1 FROM spawns WHERE abs(x+1986)<20 AND abs(y-138)<20)");
			if (ok) ok = CityProperty_Exec("INSERT INTO spawns(name,x,y,z,a) SELECT 'Аэропорт LV',1685.7,1447.7,10.77,270 WHERE NOT EXISTS(SELECT 1 FROM spawns WHERE abs(x-1686)<20 AND abs(y-1448)<20)");
		}
		case 2:
		{
			ok = CityProperty_Exec("INSERT INTO faction_spawns(faction,name,x,y,z,a) SELECT 1,'Участок SF',-1605.5,715.7,13.87,180 WHERE NOT EXISTS(SELECT 1 FROM faction_spawns WHERE faction=1 AND abs(x+1605)<30)");
			if (ok) ok = CityProperty_Exec("INSERT INTO faction_spawns(faction,name,x,y,z,a) SELECT 1,'Участок LV',2286.8,2420.1,10.82,180 WHERE NOT EXISTS(SELECT 1 FROM faction_spawns WHERE faction=1 AND abs(x-2287)<30)");
			if (ok) ok = CityProperty_Exec("INSERT INTO faction_spawns(faction,name,x,y,z,a) SELECT 2,'Больница SF',-2655.4,638.1,14.45,180 WHERE NOT EXISTS(SELECT 1 FROM faction_spawns WHERE faction=2 AND abs(x+2655)<30)");
			if (ok) ok = CityProperty_Exec("INSERT INTO faction_spawns(faction,name,x,y,z,a) SELECT 2,'Больница LV',1607.2,1818.4,10.82,0 WHERE NOT EXISTS(SELECT 1 FROM faction_spawns WHERE faction=2 AND abs(x-1607)<30)");
		}
		case 3:
		{
			for (new vw=801; vw<=803 && ok; vw++)
			{
				format(query,sizeof query,"INSERT INTO houses(price,x,y,z,oint,oworld,ix,iy,iz,interior) SELECT 30000,2214.62,-1144.8,1025.8,15,%d,223.0731,1287.0825,1082.1406,1 WHERE NOT EXISTS(SELECT 1 FROM houses WHERE oworld=%d) AND (SELECT COUNT(*) FROM houses)<%d",vw,vw,MAX_HOUSES);
				ok = CityProperty_Exec(query);
			}
		}
		case 5:
		{
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'factoryls',2430,-2465,13.63,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'factorysf',-1702,57,3.55,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'factorylv',1055,2130,10.82,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'dormls',2229.9,-1159.8,25.9,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'dormsf',-1754.2,962.9,24.88,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'dormlv',2166.3,2162.9,10.82,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'sfpd',-1605.5,710.9,13.87,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'lvpd',2286.8,2424.4,10.82,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'emssf',-2655.4,638.1,14.45,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
			if (ok) ok = CityProperty_Exec("INSERT OR IGNORE INTO teleports(name,x,y,z,a) SELECT 'emslv',1607.2,1818.4,10.82,0 WHERE (SELECT COUNT(*) FROM teleports)<60");
		}
		case 4:
		{
			static const names[][] = {"Ocean Docks","Easter Basin","LVA Freight"};
			static const Float:yards[][3] = {{2430.0,-2465.0,13.63},{-1702.0,57.0,3.55},{1055.0,2130.0,10.82}};
			for (new i=0; i<sizeof names && ok; i++)
			{
				format(query,sizeof query,"INSERT INTO factories(name,kind) SELECT '%s',2 WHERE NOT EXISTS(SELECT 1 FROM factories WHERE name='%s') AND (SELECT COUNT(*) FROM factories)<%d",names[i],names[i],MAX_FACTORIES);
				ok = CityProperty_Exec(query);
				if (!ok) break;
				r = DB_ExecuteQuery(gDB,"SELECT last_insert_rowid(), changes()");
				if (r == DBResult:0) { ok=false; break; }
				new id=DB_GetFieldInt(r,0), inserted=DB_GetFieldInt(r,1);
				DB_FreeResultSet(r);
				if (!inserted) continue;
				for (new p=0; p<4 && ok; p++)
				{
					format(query,sizeof query,"INSERT INTO factory_points(factory,point,x,y,z) VALUES(%d,%d,%f,%f,%f)",id,p,yards[i][0]+float(p%2)*7.0,yards[i][1]+float(p/2)*7.0,yards[i][2]);
					ok = CityProperty_Exec(query);
				}
			}
		}
	}
	format(query,sizeof query,"INSERT INTO city_property_seeds(seed) VALUES('world1-%d')",group);
	if (ok && CityProperty_Exec(query) && CityProperty_Exec("COMMIT")) return;
	CityProperty_Exec("ROLLBACK");
	printf("[World] Seed group %d failed",group);
}
