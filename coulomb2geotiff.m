function coulomb2geotiff
% code to read an output coulomb file from Coulomb and convert it to a GIS-readable geotiff
% v 0.1 05/2026 - Manuel Diercks

% Script is tested for UTM coordinates. Geographic coordinates will be
% converted to UTM; other CRS may work but haven't been tested.

% Steps:
% 1 - run the script
% 2 - select the coulomb output file (.cou)
% 3 - set the coordinate reference system
% 4 - set the output file

%% read data
[cou_path,cou_file] = uigetfile({'*.cou'}); %{'*.cou';'*.dat'}
disp('Select your Coulomb output file (.cou or .dat)')

data = readtable(fullfile(cou_file,cou_path),'FileType','delimitedtext');
data.Properties.VariableNames = {'X','Y','depth','normal','shear','coulomb'};
data(1:10,:)

%% select Coordinate Reference System
crs_type = questdlg('Select the Coordinate Reference System (CRS):','Coordinate Reference System', ...
    'Geographic','UTM','Other','Geographic');

switch crs_type
    case 'Geographic'
        [UTMx,UTMy,utm_zone]=wgs2utm(data.X,data.Y);
        if data.Y > 0
            crs_code = str2double(['326',num2str(round(mean(utm_zone)))]); %north
            hemi = 'north';
        else
            crs_code = str2double(['327',num2str(round(mean(utm_zone)))]); %south
            hemi = 'south';
        end
        data.X = UTMx;
        data.Y = UTMy;
        fprintf('Coordinates were converted to UTM zone %s %s %s',[num2str(round(mean(utm_zone))) hemi newline])
    case 'UTM'
        crsData = utm_select;
        crs_code = str2double(crsData.crs_code);
        if all(data.X <= 10000) %some input files contain UTM values /1000 to save space. Correcting here.
            data.X = data.X.*1000;
            data.Y = data.Y.*1000;
            fprintf('UTM values below minimum; multiplied by 1000. \n')
        end
    case 'Other'
        crs_select = inputdlg('Enter the EPSG number of your CRS:','Enter EPSG:',[1 45],{'32630'});
        crs_code = str2double(crs_select);
    otherwise % Cancel or closed dialog
        error('Operation canceled by user.');
end

%% building georaster
% determine unique sorted coordinates and grid spacing
x = data.X(:);
y = data.Y(:);
v = data.coulomb(:);

ux = unique(x);
uy = unique(y);

% infer resolution (assumes regular grid)
if numel(ux) > 1
    dx = median(diff(sort(ux)));
else
    dx = 1;
end
if numel(uy) > 1
    dy = median(diff(sort(uy)));
else
    dy = 1;
end

% create regular grid covering the data extents
xq = min(ux):dx:max(ux);
yq = min(uy):dy:max(uy);

% create meshgrid for interpolation (note: geotiff convention typically X=lon, Y=lat)
[Xq,Yq] = meshgrid(xq,yq);

% interpolate scattered data onto the grid using nearest to preserve values where possible
Vq = griddata(x,y,v,Xq,flip(Yq),'natural');

% replace NaNs with a nodata value
nodata = -9999;
Vq_filled = Vq;
Vq_filled(isnan(Vq_filled)) = nodata;

% prepare spatial referencing object (map raster reference). 
% Assume coordinates are in the same units as X,Y and that they refer to pixel centers.
R = maprasterref('XWorldLimits',[min(xq) max(xq)], ...
                 'YWorldLimits',[min(yq) max(yq)], ...
                 'RasterSize',size(Vq_filled), ...
                 'ColumnsStartFrom','north');

% prompt for output filename
[filename, pathname] = uiputfile('*.tif','Save GeoTIFF as');
if isequal(filename,0)
    warning('User canceled GeoTIFF export.');
else
    outfile = fullfile(pathname, filename);
    % write geotiff (no coordinate reference system specified)
    geotiffwrite(outfile, Vq_filled, R, 'TiffTags', struct('Compression','LZW'), 'CoordRefSysCode', crs_code);
end
fprintf('Geotiff exported to %s \n',outfile)

%% UTM selection function
function crsData = utm_select
    % set up ui for utm selection
    utm_ui = uifigure('Name','Select UTM Zone and Hemisphere','Position',[100 100 300 180]);
    uilabel(utm_ui,'Position',[10 144 266 23],'Text','Set the UTM zone:','HorizontalAlignment','center');
    utm_zone_spinner = uispinner(utm_ui,'Position',[78 90 57 22],'Value',30,'Limits',[1 60],'Step',1);
    uilabel(utm_ui,'HorizontalAlignment','right','Position',[10 90 60 22],'Text','UTM zone');
    hemisphere_bg = uibuttongroup(utm_ui,'BorderType','none','Position',[10 50 135 37]);
    northbutton = uiradiobutton(hemisphere_bg,'Position',[11 5 58 22],'Value',true,'Text','north');
    southbutton = uiradiobutton(hemisphere_bg,'Position',[69 5 65 22],'Text','south');
    selectonmapbutton = uibutton(utm_ui,'Position',[166 90 110 25],'Text','Select on map','ButtonPushedFcn',@(selectonmapbutton,event) utm_selectonmap(northbutton, southbutton, utm_zone_spinner));
    okbutton = uibutton(utm_ui,'Position',[122 7 45 23],'Text','OK','ButtonPushedFcn',@(okbutton,event) def_utm(utm_zone_spinner,northbutton,southbutton,utm_ui));
    
    uiwait(utm_ui) % wait until OK button is pushed
    crsData = utm_ui.UserData;
    close(utm_ui)

    %% nested function converting the output of the map selection
    function [northbutton,southbutton,utm_zone_spinner] = utm_selectonmap(northbutton, southbutton, utm_zone_spinner)
        zone = utmzone;
        if double(zone(end)) - 64 < 14
            set(southbutton,'Value',true)
        elseif double(zone(end)) - 64 >= 14
            set(northbutton,'Value',true)
        else
            errordlg('UTM zone cannot be assigned')
            return
        end
        if length(zone) == 3
            set(utm_zone_spinner,'Value',str2double(zone(1:2)))
        else
            set(utm_zone_spinner,'Value',str2double(zone(1)))
        end
    end

    %% nested function defining the EPSG code for UTM zones, based on user input
    function crs_code = def_utm(utm_zone_spinner,northbutton,southbutton,utm_ui)
        crs_code = '32xxx'; %all WGS84 UTM zones start with 32
        if northbutton.Value == true
            crs_code(3)='6';
        elseif southbutton.Value == true
            crs_code(3)='7';
        end
        if utm_zone_spinner.Value < 10
            crs_code(4) = '0';
            crs_code(5) = num2str(utm_zone_spinner.Value);
        else
            crs_code(4:5)=num2str(utm_zone_spinner.Value);
        end
        utm_ui.UserData.crs_code = crs_code;
        uiresume(utm_ui)
    end
end
end