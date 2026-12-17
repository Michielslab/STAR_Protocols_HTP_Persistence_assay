// =============================================================================
//  Count_Microcolonies.ijm
//
//  Counts microcolonies on spotted-plate images, picks one countable dilution
//  per sample, and reports CFU/mL and surviving fractions.
//
//  HOW TO RUN IT
//    1. Edit > Options > Memory & Threads... : set 4000 MB and restart Fiji.
//    2. Plugins > Macros > Run... and choose this file.
//    3. Fill in the dialog that appears, then wait. About 8 s per image.
//
//  WHAT YOU NEED
//    - a folder of spot images (subfolders are searched as well)
//    - a Weka classifier file. colony_classifier.model is supplied; train your
//      own if your organisms or your imaging differ. See the README.
//
//  HOW THE IMAGES MUST BE NAMED
//      <replicate>_<timepoint>_d<dilution>_Well<well>.png
//      A1_T0_d-3_WellA01.png
//    An image whose name does not follow this is still counted, it just cannot
//    be placed in a dilution series, so it gets no CFU/mL and no surviving
//    fraction.
//
//  WHAT YOU GET, in the results folder
//      counts.csv     one row per image: the automatic count of every dilution
//      samples.csv    one row per sample: chosen dilution, your corrected
//                     count, CFU/mL
//      survival.csv   one row per sample: CFU/mL against the first timepoint
//      points/        colony positions, one csv per image
//
//  Stopping is safe. Everything is written as it is produced, and running the
//  macro again skips whatever is already in counts.csv and samples.csv.
// =============================================================================


// ----------------------------------------------------------------- settings
// These are the values measured on the development data set. Change them here
// if you need to; the dialog asks for the ones that are worth changing often.

var PROB     = 0.50;   // pixel is colony above this classifier probability
var MIN_AREA = 400;    // smallest object kept, in full-resolution pixels
var SCALE    = 2;      // classify at 1/SCALE size. Your classifier must have
                       // been trained on images scaled the same way.
var SPOT_UL  = 5;      // volume spotted, microlitres
var IMAGED   = 1.00;   // fraction of the SPOT AREA that the image covers.
                       // 1 = the whole spot is in the image. If the microscope
                       // images a field inside the spot, the colonies counted
                       // are only that fraction of the spotted volume, and
                       // CFU/mL is too low by 1/IMAGED without this.
var REVIEW   = true;   // correct the chosen spots by clicking
var FRESH    = true;   // start again rather than carrying on from last time

var EXT = newArray(".png", ".tif", ".tiff", ".jpg", ".jpeg");

// ------------------------------------------------------------------ globals
var inDir = "", outDir = "", modelPath = "", workDir = "", ptsDir = "";
var rawCsv = "", sampleCsv = "", survCsv = "", logTxt = "";

// one entry per image
var iRel  = newArray(0);   // path relative to the image folder
var iRep  = newArray(0);
var iTime = newArray(0);
var iWell = newArray(0);
var iDil  = newArray(0);   // dilution exponent as text, "" if not understood
var iAuto = newArray(0);   // automatic count
var iCount = newArray(0);  // count after correction, -1 if none
var iStat  = newArray(0);  // "" not reviewed / counted / unusable / image not found
var USED = "counted and used for CFU";

// one entry per sample, filled during review
var sKey  = newArray(0);

var FOUND = newArray(0);   // scratch for the recursive file search
var ALL   = newArray(0);   // every image found this run, full paths
var sliceWarning = false;
var sliceChecked = false;
var MISSING = 0;
var lastReview = "";
var ALREADY = 0;            // samples already recorded by an earlier run
var REVIEWED = 0;           // samples corrected by hand in this run            // images counts.csv names but that are not there

main();


// =============================================================================
//  main
// =============================================================================
function main() {
    if (!setup()) return;

    images = listImages(inDir);
    if (images.length == 0) {
        showMessage("No images", "No images found under\n" + inDir);
        return;
    }
    ALL = images;
    IJ.log("image folder: " + inDir);
    IJ.log("first image:  " + images[0]);

    readCounts();
    dropStale();
    todo = pending(images);

    if (todo.length > 0) {
        if (!startWeka()) return;
        classify(todo);
    }

    writeSettings();
    nReviewed = review();
    writeCounts();
    writeSamples();
    writeSurvival();
    // each call on its own: a string-returning function cannot be the left
    // operand of a concatenation
    tail = "" + missingWarning();
    tail = tail + wekaWarning();

    showMessage("Done",
        "" + images.length + " images.\n"
        + "   " + nReviewed + " corrected by hand in this run\n"
        + "   " + ALREADY + " already done by an earlier run\n \n"
        + "Results are in\n" + outDir + "\n \n"
        + "CFU/mL from " + d2s(SPOT_UL * IMAGED, 3) + " microlitres of spot per image"
        + "\n(" + SPOT_UL + " ul spotted x " + IMAGED + " of the spot imaged)\n \n"
        + "counts.csv    every image, with your corrected count\n"
        + "samples.csv   the spot you ticked per sample, with CFU/mL\n"
        + "survival.csv  surviving fractions\n"
        + tail);
}


// =============================================================================
//  setup: one dialog for everything
// =============================================================================
function setup() {
    Dialog.create("Count microcolonies");
    Dialog.addMessage("Fiji needs about 4 GB of memory for this:\n"
                    + "Edit > Options > Memory & Threads, then restart Fiji.");
    Dialog.addDirectory("Images", "");
    Dialog.addFile("Classifier (.model)", "");
    Dialog.addDirectory("Results go here", "");
    Dialog.addMessage("");
    Dialog.addNumber("Volume spotted", SPOT_UL, 1, 5, "microlitres");
    Dialog.addNumber("Fraction of the spot imaged", IMAGED, 2, 5,
                     "   1 = the whole spot is in the image");
    Dialog.addNumber("Sensitivity", PROB, 2, 5,
                     "   0.40 finds more, 0.60 finds less");
    Dialog.addCheckbox("Let me correct the counts by clicking", REVIEW);
    Dialog.addCheckbox("Start again, ignoring results already in that folder", FRESH);
    Dialog.show();

    inDir     = fixSep(Dialog.getString());
    modelPath = Dialog.getString();
    outDir    = fixSep(Dialog.getString());
    SPOT_UL   = Dialog.getNumber();
    IMAGED    = Dialog.getNumber();
    PROB      = Dialog.getNumber();
    REVIEW    = Dialog.getCheckbox();
    FRESH     = Dialog.getCheckbox();

    if (inDir == "" || outDir == "" || modelPath == "") {
        showMessage("Missing", "Please choose the image folder, the classifier "
                             + "and a results folder.");
        return false;
    }
    if (!File.exists(inDir))     { showMessage("Not found", inDir); return false; }
    if (!File.exists(modelPath)) { showMessage("Not found", modelPath); return false; }
    if (startsWith(outDir, inDir)) {
        showMessage("Choose another results folder",
            "The results folder must be outside the image folder, otherwise\n"
          + "the macro reads its own output back as images next time.");
        return false;
    }

    File.makeDirectory(outDir);
    ptsDir  = outDir + "points" + File.separator;
    workDir = outDir + "working" + File.separator;
    File.makeDirectory(ptsDir);
    File.makeDirectory(workDir);

    rawCsv    = outDir + "counts.csv";
    sampleCsv = outDir + "samples.csv";
    survCsv   = outDir + "survival.csv";

    if (FRESH) {
        // keep one generation rather than deleting: troubleshooting a run
        // should never cost the counts from the run before it
        keepPrevious(rawCsv);
        keepPrevious(sampleCsv);
        keepPrevious(survCsv);
    }
    if (!File.exists(rawCsv))
        File.append("image,replicate,timepoint,well,dilution,automatic_count,"
                  + "colonies,status", rawCsv);
    if (!File.exists(sampleCsv)) {
        h = sampleHeader();
        File.append(h, sampleCsv);
    }
    return true;
}

// Move a results file aside as <name>_previous.csv, replacing any earlier one.
function keepPrevious(p) {
    if (!File.exists(p)) return;
    old = "" + noExt(p);
    old = old + "_previous.csv";
    if (File.exists(old)) File.delete(old);
    File.rename(p, old);
    IJ.log("previous " + File.getName(p) + " kept as " + File.getName(old));
}


// =============================================================================
//  finding and naming images
// =============================================================================
function listImages(dir) {
    FOUND = newArray(0);
    scan(dir);
    Array.sort(FOUND);
    return FOUND;
}

function scan(dir) {
    list = getFileList(dir);
    for (i = 0; i < list.length; i++) {
        if (endsWith(list[i], "/") || endsWith(list[i], "\\")) {
            if (!isOutputFolder(list[i])) scan(dir + list[i]);
        } else if (isImage(list[i])) {
            FOUND = Array.concat(FOUND, dir + list[i]);
        }
    }
}

// Folders this macro writes into, plus the ones the training macro writes.
// Skipped so that probability maps and old results are never read back as if
// they were spot images.
function isOutputFolder(name) {
    n = toLowerCase(substring(name, 0, lengthOf(name) - 1));
    if (n == "result" || n == "results") return true;
    if (n == "working" || n == "points" || n == "prob") return true;
    return false;
}

function isImage(name) {
    low = toLowerCase(name);
    hit = false;
    for (i = 0; i < EXT.length; i++) if (endsWith(low, EXT[i])) hit = true;
    if (!hit) return false;
    stem = noExt(low);
    // skip hand-marked overlays, so a folder of old manual counts is safe
    if (endsWith(stem, "_count") || endsWith(stem, "_counts")) return false;
    return true;
}

function noExt(name) {
    dot = lastIndexOf(name, ".");
    if (dot < 1) return name;
    return substring(name, 0, dot);
}

// Returns replicate, timepoint, well, dilution read out of the file name.
// Unrecognised parts come back empty.
function parseName(name) {
    rep = ""; tp = ""; well = ""; dil = "";
    t = split(noExt(name), "_");
    for (i = 0; i < t.length; i++) {
        s = t[i];
        if (tp == "" && matches(s, "[Tt][0-9]+")) { tp = toUpperCase(s); }
        else if (well == "" && matches(s, "(?i)well.+")) { well = substring(s, 4); }
        else if (dil == "" && matches(s, "[Dd]-?[0-9]+")) { dil = substring(s, 1); }
        else if (rep == "") { rep = s; }
    }
    return newArray(rep, tp, well, dil);
}

function sampleKey(r, t, w) { return r + "|" + t + "|" + w; }

function sampleHeader() {
    return "replicate,timepoint,well,dilution,colonies,automatic_count,"
         + "cfu_per_ml,status,image";
}


// =============================================================================
//  reading back what a previous run already did
// =============================================================================
function readCounts() {
    if (!File.exists(rawCsv)) return;
    lines = split(File.openAsString(rawCsv), "\n");
    for (i = 1; i < lines.length; i++) {
        if (lengthOf(lines[i]) < 3) continue;
        f = split(lines[i], "(,)");
        if (f.length < 6) continue;
        iRel  = Array.concat(iRel,  f[0]);
        iRep  = Array.concat(iRep,  f[1]);
        iTime = Array.concat(iTime, f[2]);
        iWell = Array.concat(iWell, f[3]);
        iDil  = Array.concat(iDil,  f[4]);
        iAuto = Array.concat(iAuto, parseInt(f[5]));
        v = -1; st = "";
        if (f.length > 6) { if (lengthOf(f[6]) > 0) v = parseInt(f[6]); }
        if (f.length > 7) st = f[7];
        iCount = Array.concat(iCount, v);
        iStat  = Array.concat(iStat, st);
    }
}


// counts.csv belongs to one image folder. If it was written by an earlier run
// over a different folder, its rows name images that are not here now; those
// rows would otherwise become samples with nothing to show the operator.
function dropStale() {
    before = iRel.length;
    kR = newArray(0); kP = newArray(0); kT = newArray(0);
    kW = newArray(0); kD = newArray(0); kA = newArray(0);
    kC = newArray(0); kS = newArray(0);
    for (i = 0; i < iRel.length; i++) {
        here = findImage(i);
        if (here == "") continue;
        kR = Array.concat(kR, iRel[i]);   kP = Array.concat(kP, iRep[i]);
        kT = Array.concat(kT, iTime[i]);  kW = Array.concat(kW, iWell[i]);
        kD = Array.concat(kD, iDil[i]);   kA = Array.concat(kA, iAuto[i]);
        kC = Array.concat(kC, iCount[i]); kS = Array.concat(kS, iStat[i]);
    }
    iRel = kR; iRep = kP; iTime = kT; iWell = kW; iDil = kD; iAuto = kA;
    iCount = kC; iStat = kS;
    dropped = before - iRel.length;
    if (dropped == 0) return;
    IJ.log("" + dropped + " of " + before + " rows in counts.csv name images that"
         + " are not under this image folder, and were ignored");
    showMessage("counts.csv is from another folder",
        "" + dropped + " of " + before + " rows in\n" + rawCsv + "\nname images that are"
      + " not under\n" + inDir + "\n \n"
      + "They were written by an earlier run over a different\n"
      + "folder and will be ignored.\n \n"
      + "Give each image folder its own results folder to avoid this.");
}

function pending(images) {
    out = newArray(0);
    for (i = 0; i < images.length; i++) {
        rel = substring(images[i], lengthOf(inDir));
        if (indexOfString(iRel, rel) < 0) out = Array.concat(out, images[i]);
    }
    return out;
}

function indexOfString(arr, s) {
    for (i = 0; i < arr.length; i++) if (arr[i] == s) return i;
    return -1;
}


// =============================================================================
//  classifying and counting
// =============================================================================
function startWeka() {
    // Weka needs an image open before it will start.
    newImage("start", "8-bit black", 256, 256, 1);
    run("Trainable Weka Segmentation");
    wait(6000);
    call("trainableSegmentation.Weka_Segmentation.loadClassifier", modelPath);
    wait(2000);
    // the blank image is left open on purpose: the plugin has taken it over and
    // closing it from the macro can close the plugin with it
    return true;
}

function classify(todo) {
    setOption("BlackBackground", true);
    run("Set Measurements...", "area centroid redirect=None decimal=2");
    t0 = getTime();
    for (i = 0; i < todo.length; i++) {
        rel = substring(todo[i], lengthOf(inDir));
        showStatus("counting " + (i + 1) + "/" + todo.length);
        showProgress(i, todo.length);
        n = countOne(todo[i], rel);
        if (n < 0) {
            IJ.log("could not classify: " + rel);
            if (i == 0) {
                showMessage("Weka did not answer",
                    "The classifier produced nothing for the first image.\n \n"
                  + File.getName(modelPath) + "\n \n"
                  + "If Weka said \"Error while loading train header\", the file was\n"
                  + "written by a NEWER Trainable Weka Segmentation than this Fiji\n"
                  + "has. Run Help > Update... and restart, or train your own\n"
                  + "classifier with Train_Classifier.ijm, which writes one your\n"
                  + "own Fiji can always read.\n \n"
                  + "Otherwise check that the Trainable Weka Segmentation window\n"
                  + "is open and that the file really is a Weka classifier.");
                return;
            }
            continue;
        }
        p = parseName(File.getName(rel));
        File.append(rel + "," + p[0] + "," + p[1] + "," + p[2] + "," + p[3] + ","
                    + n + ",,", rawCsv);
        iRel  = Array.concat(iRel,  rel);
        iRep  = Array.concat(iRep,  p[0]);
        iTime = Array.concat(iTime, p[1]);
        iWell = Array.concat(iWell, p[2]);
        iDil  = Array.concat(iDil,  p[3]);
        iAuto = Array.concat(iAuto, n);
        iCount = Array.concat(iCount, -1);
        iStat  = Array.concat(iStat, "");

        if (i == 4 || i == todo.length - 1) {
            per = (getTime() - t0) / (i + 1) / 1000;
            IJ.log("" + d2s(per, 1) + " s per image");
        }
    }
    showProgress(1, 1);
}

// Counts one image. Returns the count, or -1 if the classifier gave nothing.
function countOne(path, rel) {
    open(path);
    run("8-bit");
    if (SCALE > 1) {
        w = round(getWidth() / SCALE);
        h = round(getHeight() / SCALE);
        run("Size...", "width=" + w + " height=" + h + " average interpolation=Bilinear");
    }
    saveAs("Tiff", workDir + "spot.tif");
    close("spot.tif");      // closed by name, never close("*"): the Weka window
                            // is an image window too and would close with it

    prob = applyWeka("spot.tif");
    if (prob == "") return -1;

    selectWindow(prob);
    checkSlices();
    setSlice(1);                       // class 1 is the colonies
    run("Duplicate...", "title=colony");
    selectWindow(prob);
    close();

    selectWindow("colony");
    setThreshold(PROB, 1000000);
    run("Convert to Mask");
    run("Fill Holes");
    run("Open");
    run("Watershed");
    minA = MIN_AREA / (SCALE * SCALE);
    run("Analyze Particles...", "size=" + minA + "-Infinity pixel display clear");
    n = nResults;

    xs = newArray(n);
    ys = newArray(n);
    for (r = 0; r < n; r++) {
        xs[r] = round(getResult("X", r) * SCALE);
        ys[r] = round(getResult("Y", r) * SCALE);
    }
    writePoints(rel, xs, ys);
    close("colony");
    run("Clear Results");
    return n;
}

// Hands one file to the classifier and returns the title of the window that
// appeared. The window's name differs between Weka versions, so it is found by
// comparing the list of open images before and after the call.
function applyWeka(name) {
    before = getList("image.titles");
    call("trainableSegmentation.Weka_Segmentation.applyClassifier",
         workDir, name, "showResults=true", "storeResults=false",
         "probabilityMaps=true", "");
    t0 = getTime();
    while (getTime() - t0 < 300000) {
        wait(300);
        after = getList("image.titles");
        for (i = 0; i < after.length; i++)
            if (indexOfString(before, after[i]) < 0) return after[i];
    }
    return "";
}

// The colony class must be class 1. If it was painted the other way round
// every count is wrong, so the two slices are compared once and the warning is
// repeated at the end.
function checkSlices() {
    if (sliceChecked || nSlices < 2) return;
    sliceChecked = true;
    setSlice(1); getStatistics(a, m1);
    setSlice(2); getStatistics(a, m2);
    IJ.log("class 1 mean probability " + d2s(m1, 3)
         + ", class 2 " + d2s(m2, 3));
    if (m1 > m2) {
        sliceWarning = true;
        IJ.log("WARNING: class 1 covers more of the image than class 2. In this"
             + " classifier class 1 looks like the background, not the colonies."
             + " Retrain with the colonies as class 1.");
    }
    setSlice(1);
}

function writePoints(rel, xs, ys) {
    s = "x,y\n";
    for (i = 0; i < xs.length; i++) s = s + xs[i] + "," + ys[i] + "\n";
    File.saveString(s, ptsDir + flatten(rel) + ".csv");
}

// The array must be put in a variable before it is returned: "return
// readPoints(rel, 0);" hands back the number 0 instead of the array.
function readPointsX(rel) { v = readPoints(rel, 0); return v; }
function readPointsY(rel) { v = readPoints(rel, 1); return v; }

function readPoints(rel, col) {
    out = newArray(0);
    f = ptsDir + flatten(rel) + ".csv";
    if (!File.exists(f)) return out;
    lines = split(File.openAsString(f), "\n");
    for (i = 1; i < lines.length; i++) {
        if (lengthOf(lines[i]) < 3) continue;
        v = split(lines[i], "(,)");
        if (v.length < 2) continue;
        out = Array.concat(out, parseInt(v[col]));
    }
    return out;
}

function flatten(rel) {
    s = replace(noExt(rel), "\\\\", "__");
    s = replace(s, "/", "__");
    return s;
}


// =============================================================================
//  choosing a dilution and correcting the count
// =============================================================================

// Every image of every series is reviewed, in dilution order, so nothing is
// judged countable or uncountable by the macro. The operator ticks the one
// spot per sample that CFU/mL should be computed from.

function dilLabel(d) {
    if (d == "") return "(no dilution in name)";
    return "d" + d;
}

// The series this image belongs to, as text: every dilution, what was found
// automatically, what it was corrected to, and which one feeds CFU/mL.
function seriesText(members, here) {
    s = "";
    for (k = 0; k < members.length; k++) {
        j = members[k];
        mark = "   ";
        if (j == here) mark = ">  ";
        got = "   not yet";
        if (iStat[j] == "unusable") got = "   unusable";
        else if (iCount[j] >= 0) got = "   counted " + iCount[j];
        use = "";
        if (iStat[j] == USED) use = "   <- CFU/mL";
        s = s + mark + dilLabel(iDil[j]) + "   found " + iAuto[j] + got + use + "\n";
    }
    return s;
}

// Members of one sample, most concentrated first.
function seriesOf(key) {
    mem = newArray(0);
    for (i = 0; i < iRel.length; i++) {
        k = sampleKey(iRep[i], iTime[i], iWell[i]);
        if (iTime[i] == "" || iWell[i] == "") k = iRel[i];
        if (k == key) mem = Array.concat(mem, i);
    }
    for (p = 0; p < mem.length; p++) {           // sort by exponent, descending
        for (q = p + 1; q < mem.length; q++) {
            ep = expOf(mem[p]); eq = expOf(mem[q]);
            if (eq > ep) { t = mem[p]; mem[p] = mem[q]; mem[q] = t; }
        }
    }
    return mem;
}

function expOf(j) {
    if (iDil[j] == "") return 0;
    return parseInt(iDil[j]);
}

// Walks every image, sample by sample. Returns how many images were reviewed.
function review() {
    if (REVIEW) {
        // numbered markers: the operator sees the running count while clicking
        run("Point Tool...", "type=Circle color=Yellow size=Medium label counter=0");
        setTool("multipoint");
    }

    keys = newArray(0);
    for (i = 0; i < iRel.length; i++) {
        k = sampleKey(iRep[i], iTime[i], iWell[i]);
        if (iTime[i] == "" || iWell[i] == "") k = iRel[i];
        if (indexOfString(keys, k) < 0) keys = Array.concat(keys, k);
    }

    REVIEWED = 0; ALREADY = 0; MISSING = 0;
    total = iRel.length;
    seen = 0;
    stop = false;
    for (g = 0; g < keys.length && !stop; g++) {
        members = seriesOf(keys[g]);
        for (m = 0; m < members.length && !stop; m++) {
            j = members[m];
            seen++;
            if (iStat[j] != "") { ALREADY = ALREADY + 1; continue; }
            if (!REVIEW) continue;   // classify-only run: nothing is marked done

            here = findImage(j);
            if (here == "") {
                MISSING = MISSING + 1;
                iCount[j] = iAuto[j];
                iStat[j] = "image not found";
                IJ.log("image not found, automatic count kept: " + iRel[j]);
                continue;
            }
            showStatus("image " + seen + " of " + total);
            showProgress(seen, total);
            stop = reviewOne(members, j, seen, total);
            REVIEWED = REVIEWED + 1;
            writeCounts();
            writeSamples();
            writeSurvival();
        }
    }
    return REVIEWED;
}

// One image: correct the points, say whether it is the spot to use.
function reviewOne(members, j, n, total) {
    head = iRep[j] + "  " + iTime[j] + "  well " + iWell[j];
    if (iWell[j] == "") head = File.getName(iRel[j]);
    caption = "" + n + "/" + total + "   " + head + "   " + dilLabel(iDil[j])
            + "   -   " + iAuto[j] + " found automatically";
    title = openForReview(j, caption);

    table = seriesText(members, j);
    Dialog.createNonBlocking("Image " + n + " of " + total + "   -   " + head);
    Dialog.addMessage(table);
    Dialog.addMessage("Every colony found is marked with a numbered yellow\n"
                    + "circle, so the last number is the count.\n \n"
                    + "Click to add one it missed, alt-click a point to remove it.\n \n"
                    + "Tick the box below on the ONE spot of this series that\n"
                    + "CFU/mL should come from. Without it the sample gets a\n"
                    + "count but no CFU/mL.\n \n"
                    + "Cancel or Esc stops the macro. Nothing is lost:\n"
                    + "run it again and it carries on from here.");
    Dialog.addCheckbox("Use this spot for CFU/mL", false);
    Dialog.addCheckbox("Unusable - record no count", false);
    Dialog.addCheckbox("Stop after this one", false);
    Dialog.show();

    use      = Dialog.getCheckbox();
    unusable = Dialog.getCheckbox();
    stop     = Dialog.getCheckbox();

    if (unusable) {
        closeIfOpen(title);
        iCount[j] = -1;
        iStat[j] = "unusable";
    } else {
        iCount[j] = harvest(title, j);
        iStat[j] = "counted";
        if (use) {
            for (k = 0; k < members.length; k++)     // only one per series
                if (iStat[members[k]] == USED) iStat[members[k]] = "counted";
            iStat[j] = USED;
        }
        diff = iCount[j] - iAuto[j];
        sign = "+";
        if (diff < 0) sign = "";
        extra = "";
        if (use) extra = "   <- CFU/mL";
        IJ.log("" + n + "/" + total + "   " + head + "   " + dilLabel(iDil[j])
             + "   automatic " + iAuto[j] + "  ->  counted " + iCount[j]
             + "   (" + sign + diff + ")" + extra);
    }
    return stop;
}

// counts.csv is rewritten rather than appended, because corrections arrive
// after the row was first written.
function writeCounts() {
    s = "image,replicate,timepoint,well,dilution,automatic_count,colonies,status\n";
    for (i = 0; i < iRel.length; i++) {
        col = "";
        if (iCount[i] >= 0) col = "" + iCount[i];
        s = s + iRel[i] + "," + iRep[i] + "," + iTime[i] + "," + iWell[i] + ","
              + iDil[i] + "," + iAuto[i] + "," + col + "," + iStat[i] + "\n";
    }
    File.saveString(s, rawCsv);
}

// One row per sample, from the spot the operator ticked.
function writeSamples() {
    keys = newArray(0);
    h = sampleHeader();
    s = h + "\n";
    for (i = 0; i < iRel.length; i++) {
        k = sampleKey(iRep[i], iTime[i], iWell[i]);
        if (iTime[i] == "" || iWell[i] == "") k = iRel[i];
        if (indexOfString(keys, k) >= 0) continue;
        keys = Array.concat(keys, k);

        mem = seriesOf(k);
        pick = -1;
        for (m = 0; m < mem.length; m++) if (iStat[mem[m]] == USED) pick = mem[m];
        if (pick < 0) {
            s = s + iRep[mem[0]] + "," + iTime[mem[0]] + "," + iWell[mem[0]]
                  + ",,,,,no spot chosen for CFU," + iRel[mem[0]] + "\n";
            continue;
        }
        cfu = cfuPerMl(iCount[pick], iDil[pick]);
        cfuTxt = "";
        if (cfu >= 0) cfuTxt = d2s(cfu, 0);
        s = s + iRep[pick] + "," + iTime[pick] + "," + iWell[pick] + ","
              + dilLabel(iDil[pick]) + "," + iCount[pick] + "," + iAuto[pick] + ","
              + cfuTxt + ",counted," + iRel[pick] + "\n";
    }
    File.saveString(s, sampleCsv);
}

function findImage(j) {
    p = inDir + iRel[j];
    if (File.exists(p)) return p;
    want = File.getName(iRel[j]);
    for (i = 0; i < ALL.length; i++)
        if (File.getName(ALL[i]) == want) return ALL[i];
    return "";
}

function openForReview(j, caption) {
    p = findImage(j);
    if (p == "") return "";
    closeIfOpen(lastReview);      // in case the previous one was left open
    open(p);
    rename(caption);              // the title carries the context
    t = getTitle();
    run("Enhance Contrast", "saturated=0.35");
    xs = readPointsX(iRel[j]);
    ys = readPointsY(iRel[j]);
    if (xs.length > 0) makeSelection("point", xs, ys);
    lastReview = t;
    return t;
}

// Reads the corrected points back off the image and saves them.
function harvest(title, j) {
    if (title == "" || !isOpen(title)) return iAuto[j];
    selectWindow(title);
    xs = newArray(0); ys = newArray(0);
    if (selectionType() == 10) getSelectionCoordinates(xs, ys);
    writePoints(iRel[j], xs, ys);
    close(title);
    return xs.length;
}

function closeIfOpen(title) { if (title != "" && isOpen(title)) close(title); }

function boolInt(b) { if (b) return 1; return 0; }

// CFU/mL = colonies x 10^-exponent x 1000 / (microlitres spotted x fraction
// of the spot that the image covers). The image is usually a field inside the
// spot, so the colonies counted represent only SPOT_UL x IMAGED microlitres.
function cfuPerMl(count, dil) {
    if (dil == "") return -1;
    e = parseInt(dil);
    if (isNaN(e)) return -1;
    if (IMAGED <= 0) return -1;
    return count * pow(10, -e) * 1000 / (SPOT_UL * IMAGED);
}


// =============================================================================
//  surviving fractions: every timepoint against the earliest one
// =============================================================================
function writeSurvival() {
    if (!File.exists(sampleCsv)) return;
    lines = split(File.openAsString(sampleCsv), "\n");
    rep = newArray(0); tp = newArray(0); well = newArray(0); cfu = newArray(0);
    for (i = 1; i < lines.length; i++) {
        if (lengthOf(lines[i]) < 3) continue;
        f = split(lines[i], "(,)");
        if (f.length < 7) continue;
        if (f[6] == "" || f[1] == "" || f[2] == "") continue;
        rep  = Array.concat(rep,  f[0]);
        tp   = Array.concat(tp,   f[1]);
        well = Array.concat(well, f[2]);
        cfu  = Array.concat(cfu,  parseFloat(f[6]));
    }
    if (rep.length == 0) return;

    s = "replicate,well,timepoint,cfu_per_ml,reference_timepoint,"
      + "reference_cfu_per_ml,surviving_fraction\n";
    for (i = 0; i < rep.length; i++) {
        ref = -1; refT = "";
        for (j = 0; j < rep.length; j++) {
            if (rep[j] != rep[i] || well[j] != well[i]) continue;
            take = false;
            if (ref < 0) take = true;
            else { hj = hours(tp[j]); hr = hours(refT); if (hj < hr) take = true; }
            if (take) { ref = cfu[j]; refT = tp[j]; }
        }
        frac = "";
        if (ref > 0) frac = d2s(cfu[i] / ref, 6);
        s = s + rep[i] + "," + well[i] + "," + tp[i] + "," + d2s(cfu[i], 0) + ","
              + refT + "," + d2s(ref, 0) + "," + frac + "\n";
    }
    File.saveString(s, survCsv);
}

function hours(t) {
    if (lengthOf(t) < 2) return 1e9;
    return parseFloat(substring(t, 1));
}


// =============================================================================
//  helpers
// =============================================================================
// What produced these tables. A results folder that cannot say how it was made
// is not much use to a reviewer.
function writeSettings() {
    s = "setting,value\n";
    s = s + "date," + replace(getTimeString(), ",", "") + "\n";
    s = s + "images," + inDir + "\n";
    s = s + "classifier," + modelPath + "\n";
    s = s + "sensitivity," + PROB + "\n";
    s = s + "min_colony_area_px," + MIN_AREA + "\n";
    s = s + "classify_scale," + SCALE + "\n";
    s = s + "volume_spotted_ul," + SPOT_UL + "\n";
    s = s + "fraction_of_spot_imaged," + IMAGED + "\n";
    s = s + "volume_represented_ul," + d2s(SPOT_UL * IMAGED, 3) + "\n";
    s = s + "cfu_per_ml_factor," + d2s(1000 / (SPOT_UL * IMAGED), 2) + "\n";
    File.saveString(s, outDir + "settings.csv");
}

function getTimeString() {
    getDateAndTime(y, mo, dow, dom, h, mi, se, ms);
    return "" + y + "-" + IJ.pad(mo + 1, 2) + "-" + IJ.pad(dom, 2)
             + " " + IJ.pad(h, 2) + ":" + IJ.pad(mi, 2);
}

function fixSep(d) {
    if (d == "") return d;
    if (!endsWith(d, File.separator)) return d + File.separator;
    return d;
}

function missingWarning() {
    if (MISSING == 0) return "";
    return "\n \n" + MISSING + " images could not be opened, so their automatic\n"
         + "count was kept uncorrected. See the Log.";
}

function wekaWarning() {
    if (!sliceWarning) return "";
    return "\n \nWARNING: in your classifier, class 1 looks like the background\n"
         + "rather than the colonies. See the Log window.";
}
