# Run inside crw/: Rscript stats.R [maximum months].
# Joins daily SST, SST anomaly, MMM, HotSpot and Bleaching Alert Area to the DHW written by history.R.
source("history.R")
products <- data.frame(
  path=c("sst/%Y/coraltemp_v3.1_%Y%m%d.nc","ssta/%Y/ct5km_ssta_v3.1_%Y%m%d.nc","baa5/%Y/ct5km_baa5_v3.1_%Y%m%d.nc"),
  key=c("analysed_sst","sea_surface_temperature_anomaly","bleaching_alert_area"),
  low=c(-5,-30,0),high=c(45,30,7),row.names=c("sst","ssta","alert"))
stats_path <- function(folder,month) file.path(folder,format(month,"CRW_%Y-%m.csv.xz"))
stats_columns <- c("date","ID","sst","ssta","mmm","hotspot","dhw","alert_area","alert_max","valid_area_fraction")

fetch_product <- function(day,cells,product) {
  p <- products[product,]
  url <- paste0("https://www.star.nesdis.noaa.gov/pub/sod/mecb/crw/data/5km/v3.1_op/nc/v1.0/daily/",format(day,p$path))
  file <- tempfile(fileext=".nc")
  on.exit(unlink(file))
  code <- system2("curl",c("-sSL","--retry","5","--retry-all-errors","--max-time","300","-w","%{http_code}","-o",shQuote(file),url),stdout=TRUE)
  if(!identical(code,"200")) stop("Download failed: ",url," ",code)
  # The alert files make ncdf4 print a harmless warning about their scale factor.
  utils::capture.output(v <- read_grid(file,cells,day,p$key,p$low,p$high))
  v
}
# Area of each reef at each alert level: the level covering most of it (ties go to the higher) and the highest present.
alert_stats <- function(v,w,ids) {
  ok <- is.finite(v)
  area <- tapply(w$m2[ok],list(factor(w$ID[ok],ids),factor(v[ok],0:7)),sum,default=0)
  none <- rowSums(area)==0
  last <- function(hit) { x <- max.col(hit,ties.method="last")-1L; x[none] <- NA; x }
  list(main=last(area),max=last(area>0))
}
stats_day <- function(day,grids,mmm,ix,w,ids) {
  sst <- grids$sst[ix]
  if(!identical(is.na(sst),is.na(grids$ssta[ix])) || !identical(is.na(sst),is.na(grids$alert[ix])))
    stop("SST, anomaly and alert grids cover different cells: ",day)
  mean_of <- function(v) round(reef_stats(v,w,ids)$dhw,2)
  alert <- alert_stats(grids$alert[ix],w,ids)
  # NOAA defines HotSpot as SST minus MMM; its own HotSpot files equal this exactly.
  data.frame(date=as.character(day),ID=ids,sst=mean_of(sst),ssta=mean_of(grids$ssta[ix]),
             mmm=mean_of(ifelse(is.na(sst),NA,mmm[ix])),hotspot=mean_of(sst-mmm[ix]),
             alert_area=alert$main,alert_max=alert$max)
}
add_stats <- function(limit=1L,path="../data/CRW_DHWmax.csv",weights="weights.csv",climatology="mmm.csv",
                      daily="daily",folder="stats",fetch=fetch_product,cores=8L) {
  stopifnot(length(limit)==1,is.finite(limit),limit>=1,limit==floor(limit))
  todo <- month_starts[!file.exists(stats_path(folder,month_starts)) & file.exists(history_path(daily,month_starts))]
  if(!length(todo)) { message("No months waiting"); return(invisible(0L)) }
  todo <- head(todo,limit)
  ids <- read.csv(path,na.strings="",colClasses="character")$ID
  w <- read.csv(weights,na.strings="",colClasses=c("character",rep("numeric",3)))
  stopifnot(!anyDuplicated(ids),setequal(w$ID,ids))
  cells <- unique(w[c("lon","lat")])
  key <- function(x) paste(x$lon,x$lat)
  ix <- match(key(w),key(cells))
  clim <- read.csv(climatology)
  stopifnot(key(cells)%in%key(clim))
  mmm <- clim$mmm[match(key(cells),key(clim))]
  if(!dir.exists(folder)) dir.create(folder,recursive=TRUE)
  for(month in as.list(todo)) {
    message("Processing ",format(month,"%Y-%m"))
    days <- seq(max(month,history_start),month_end(month),by="day")
    jobs <- expand.grid(product=rownames(products),day=seq_along(days),stringsAsFactors=FALSE)
    got <- parallel::mclapply(seq_len(nrow(jobs)),function(j)
      tryCatch(fetch(days[jobs$day[j]],cells,jobs$product[j]),error=conditionMessage),
      mc.cores=cores,mc.preschedule=FALSE)
    ok <- vapply(got,function(v) is.numeric(v) && length(v)==nrow(cells),TRUE)
    if(!all(ok)) stop("Could not read ",sum(!ok)," grids, first: ",format(got[!ok][[1]]))
    out <- do.call(rbind,lapply(seq_along(days),function(i)
      stats_day(days[i],setNames(got[jobs$day==i],jobs$product[jobs$day==i]),mmm,ix,w,ids)))
    dhw <- read.csv(history_path(daily,month),colClasses="character",na.strings="")
    stopifnot(identical(dhw$date,out$date),identical(dhw$ID,out$ID))
    out$dhw <- as.numeric(ifelse(dhw$dhw=="NA",NA,dhw$dhw))
    out$valid_area_fraction <- as.numeric(dhw$valid_area_fraction)
    # Reef by reef, which compresses far better than day by day.
    out <- out[order(match(out$ID,ids),out$date),stats_columns]
    tmp <- tempfile("building-",tmpdir=folder,fileext=".csv.xz")
    con <- xzfile(tmp,"wt",compression=6)
    write.csv(out,con,row.names=FALSE,quote=FALSE)
    close(con)
    stopifnot(file.rename(tmp,stats_path(folder,month)))
  }
  invisible(length(todo))
}
if(sys.nframe()==0L) {
  args <- commandArgs(TRUE)
  add_stats(if(length(args)) as.integer(args[1]) else 1L)
}
