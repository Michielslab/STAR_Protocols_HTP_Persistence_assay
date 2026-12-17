// =============================================================================
//  Train_Classifier.ijm
//
//  Builds the training image for Count_Microcolonies.ijm, hands it to
//  Trainable Weka Segmentation, and checks the classifier you save.
//
//  WHY NOT JUST OPEN WEKA YOURSELF
//    Two things have to be right and both are easy to get wrong by hand:
//      - the training image must be at the same scale the counting macro
//        classifies at, which is half size;
//      - the classifier must be trained on several organisms and timepoints,
//        not on one image. On our data one image gave a median count error of
//        28% and twenty crops across seven organisms gave 16%.
//    This macro takes a spread of images from your folder, cuts a colony-rich
//    crop out of each, halves them, and tiles them into one picture. You paint
//    on that one picture, so everything you paint goes into the same
//    classifier.
//
//  HOW TO RUN IT
//    1. Edit > Options > Memory & Threads... : set 4000 MB and restart Fiji.
//    2. Plugins > Macros > Run... and choose this file.
//    3. Fill in the dialog. The macro builds the training picture and opens
//       Trainable Weka Segmentation on it.
//    4. Paint, train, save - the instructions stay on screen while you work.
//    5. Press OK and the macro checks the classifier you saved.
// =============================================================================


// ----------------------------------------------------------------- settings
var SCALE = 2;      // half size: must match SCALE in Count_Microcolonies.ijm
var CROP  = 512;    // size of the crop taken from each image, after halving
var NIMG  = 20;     // how many images to use
var COLS  = 5;      // tiles per row in the training picture
var PROB  = 0.50;   // the counting macro's sensitivity, used for the check

var EXT = newArray(".png", ".tif", ".tiff", ".jpg", ".jpeg");

// ------------------------------------------------------------------ globals
var inDir = "", outDir = "", montage = "";
var FOUND = newArray(0);
var USE_ALL = false;

main();


// =============================================================================
function main() {
    if (!setup()) return;

    images = listImages(inDir);
    if (images.length == 0) {
        showMessage("No images", "No images found under\n" + inDir);
        return;
    }
    picks = choose(images);
    if (picks.length == 0) {
        showMessage("No images", "Nothing selected.");
        return;
    }

    montage = build(picks);
    if (montage == "") return;

    train();
    check();
}


// =============================================================================
//  the one dialog
// =============================================================================
function setup() {
    Dialog.create("Train a microcolony classifier");
    Dialog.addMessage("Fiji needs about 4 GB of memory for this:\n"
                    + "Edit > Options > Memory & Threads, then restart Fiji.");
    Dialog.addDirectory("Images", "");
    Dialog.addDirectory("Save the classifier here", "");
    Dialog.addNumber("Use", NIMG, 0, 4, "images");
    Dialog.addNumber("Crop", CROP, 0, 4, "pixels from each");
    Dialog.addCheckbox("Use every image in that folder - I have picked them already",
                       false);
    Dialog.show();

    inDir   = fixSep(Dialog.getString());
    outDir  = fixSep(Dialog.getString());
    NIMG    = Dialog.getNumber();
    CROP    = Dialog.getNumber();
    USE_ALL = Dialog.getCheckbox();

    if (inDir == "" || outDir == "") {
        showMessage("Missing", "Please choose an image folder and a folder to "
                             + "save the classifier in.");
        return false;
    }
    if (!File.exists(inDir)) { showMessage("Not found", inDir); return false; }
    File.makeDirectory(outDir);
    return true;
}


// =============================================================================
//  finding images  (same rules as the counting macro)
// =============================================================================
function listImages(dir) { FOUND = newArray(0); scan(dir); Array.sort(FOUND); return FOUND; }

function scan(dir) {
    list = getFileList(dir);
    for (i = 0; i < list.length; i++) {
        if (endsWith(list[i], "/") || endsWith(list[i], "\\")) {
            if (!isOutputFolder(list[i])) scan(dir + list[i]);
        }
        else if (isImage(list[i])) FOUND = Array.concat(FOUND, dir + list[i]);
    }
}

// Folders these macros write into. Skipped so that probability maps and old
// results are never read back as if they were spot images.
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
    if (endsWith(stem, "_count") || endsWith(stem, "_counts")) return false;
    return true;
}

function noExt(name) {
    dot = lastIndexOf(name, ".");
    if (dot < 1) return name;
    return substring(name, 0, dot);
}

// replicate, timepoint, well and dilution out of the file name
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


// =============================================================================
//  choosing which images to train on
//
//  Keep the middle dilutions - the ends of a series are empty or overgrown -
//  and then take images at even intervals through the folder, so the training
//  set is spread over the organisms, wells and timepoints you imaged instead
//  of coming from whichever ones happen to sort first.
// =============================================================================
function choose(images) {
    if (USE_ALL) return images;

    exps = newArray(images.length);
    for (i = 0; i < images.length; i++) {
        p = parseName(File.getName(images[i]));
        if (p[3] == "") exps[i] = 0; else exps[i] = parseInt(p[3]);
    }
    sorted = Array.copy(exps);
    Array.sort(sorted);
    mid = sorted[floor(sorted.length / 2)];

    keep = newArray(0);
    for (i = 0; i < images.length; i++)
        if (abs(exps[i] - mid) <= 1) keep = Array.concat(keep, images[i]);
    if (keep.length < NIMG) keep = images;

    n = NIMG;
    if (n > keep.length) n = keep.length;
    picks = newArray(n);
    for (i = 0; i < n; i++) {
        j = 0;
        if (n > 1) j = round(i * (keep.length - 1) / (n - 1));
        picks[i] = keep[j];
    }
    return picks;
}

function indexOfString(arr, s) {
    for (i = 0; i < arr.length; i++) if (arr[i] == s) return i;
    return -1;
}


// =============================================================================
//  building the training picture
// =============================================================================
// The crops are pasted one by one onto a blank canvas. Building the picture
// this way uses nothing but Copy and Paste, which behave the same in every
// version of Fiji and in batch mode.
function build(picks) {
    setBatchMode(true);
    close("*");

    cols = COLS;
    if (picks.length < cols) cols = picks.length;
    rows = floor((picks.length + cols - 1) / cols);

    canvas = "";
    n = 0;
    for (i = 0; i < picks.length; i++) {
        showProgress(i, picks.length);
        open(picks[i]);
        run("8-bit");
        if (SCALE > 1)
            run("Size...", "width=" + round(getWidth() / SCALE)
                         + " height=" + round(getHeight() / SCALE)
                         + " average interpolation=Bilinear");
        cropBest();
        if (canvas != "") {        // never rescale: keep every tile at the
            w = getWidth();        // same scale the counting macro works at
            h = getHeight();
            if (w > tw || h > th) { makeRectangle(0, 0, minOf(w, tw), minOf(h, th));
                                    run("Crop"); }
        }
        w = getWidth(); h = getHeight();
        run("Select All");
        run("Copy");
        close();

        if (canvas == "") {
            newImage("training", "8-bit black", cols * w, rows * h, 1);
            canvas = "training";
            tw = w; th = h;
        }
        selectWindow(canvas);
        makeRectangle((n % cols) * tw, floor(n / cols) * th, w, h);
        run("Paste");
        n++;
    }
    if (canvas == "") {
        setBatchMode(false);
        showMessage("Nothing prepared", "None of the images could be opened.");
        return "";
    }

    selectWindow(canvas);
    run("Select None");
    path = outDir + "training_picture.tif";
    saveAs("Tiff", path);
    setBatchMode(false);

    IJ.log("training picture: " + n + " crops, " + getWidth() + " x " + getHeight()
         + " px, saved to " + path);
    return path;
}

// Colonies are what has sharp edges in these images, so the crop with the
// strongest edges is the one worth painting on. Candidate windows avoid the
// outer tenth of the frame, where the meniscus and the plate edge are.
function cropBest() {
    w = getWidth(); h = getHeight();
    c = CROP;
    if (c > w) c = w;
    if (c > h) c = h;
    title = getTitle();
    best = -1; bx = 0; by = 0;
    for (gy = 0; gy < 3; gy++) {
        for (gx = 0; gx < 3; gx++) {
            x = round(w * 0.1 + gx * (w * 0.8 - c) / 2);
            y = round(h * 0.1 + gy * (h * 0.8 - c) / 2);
            if (x < 0) x = 0;
            if (y < 0) y = 0;
            if (x + c > w) x = w - c;
            if (y + c > h) y = h - c;
            selectWindow(title);
            makeRectangle(x, y, c, c);
            run("Duplicate...", "title=probe");
            run("Find Edges");
            getStatistics(area, mean);
            close("probe");
            if (mean > best) { best = mean; bx = x; by = y; }
        }
    }
    selectWindow(title);
    makeRectangle(bx, by, c, c);
    run("Crop");
}


// =============================================================================
//  painting and training
// =============================================================================
function train() {
    selectWindow("training_picture.tif");
    run("Trainable Weka Segmentation");
    wait(5000);

    Dialog.createNonBlocking("Train the classifier");
    Dialog.addMessage("The training picture is open in Trainable Weka Segmentation.\n \n"
      + "1.  Draw on colonies, then press  Add to class 1.\n"
      + "        Class 1 must be the colonies. If you paint them the other way\n"
      + "        round every count comes out wrong.\n"
      + "2.  Draw on the agar between colonies, on debris, on scratches and on\n"
      + "        the edge of a spot, then press  Add to class 2.\n"
      + "3.  Press  Train classifier  and look at the overlay.\n"
      + "4.  Add strokes wherever it is wrong and train again.\n"
      + "        Two or three rounds is usually enough.\n"
      + "5.  Work across the whole picture, not just one tile. Every tile is a\n"
      + "        different organism, timepoint or well.\n"
      + "6.  Press  Save classifier  and save it as colony_classifier.model in\n"
      + "        " + outDir + "\n \n"
      + "Then press OK here and the classifier will be checked.");
    Dialog.show();
}


// =============================================================================
//  checking what was saved
// =============================================================================
function check() {
    model = File.openDialog("Select the classifier you just saved");
    if (model == "") return;

    call("trainableSegmentation.Weka_Segmentation.loadClassifier", model);
    wait(1000);

    before = getList("image.titles");
    call("trainableSegmentation.Weka_Segmentation.applyClassifier",
         outDir, File.getName(montage), "showResults=true", "storeResults=false",
         "probabilityMaps=true", "");
    prob = "";
    t0 = getTime();
    while (prob == "" && getTime() - t0 < 300000) {
        wait(300);
        after = getList("image.titles");
        for (i = 0; i < after.length; i++)
            if (indexOfString(before, after[i]) < 0) prob = after[i];
    }
    if (prob == "") {
        showMessage("No answer",
            "The classifier did not produce a probability map.\n \n"
          + "Check that the Trainable Weka Segmentation window is still open\n"
          + "and that the file you chose is a Weka classifier.");
        return;
    }

    selectWindow(prob);
    setSlice(1); getStatistics(a, m1);
    setSlice(2); getStatistics(a, m2);
    cover = coverage(prob);
    close(prob);

    msg = "Class 1 mean probability " + d2s(m1, 3)
        + ",  class 2 " + d2s(m2, 3) + "\n"
        + "Class 1 covers " + d2s(cover * 100, 1)
        + "% of the training picture above " + PROB + "\n \n";
    if (m1 > m2 || cover > 0.45)
        msg = msg + "THIS LOOKS WRONG. Class 1 is behaving like the background.\n"
                  + "Colonies are a minority of a countable spot - a few per cent.\n"
                  + "Train again with the colonies as class 1.";
    else if (cover < 0.005)
        msg = msg + "This classifier finds almost nothing. Paint more colonies,\n"
                  + "especially of the organisms that came out faintest, and train again.";
    else
        msg = msg + "This looks usable. Run Count_Microcolonies.ijm and give it\n"
                  + "this classifier.";
    IJ.log(msg);
    showMessage("Classifier check", msg);
}

// fraction of the picture the colony class claims at the counting threshold
function coverage(prob) {
    selectWindow(prob);
    setSlice(1);
    run("Duplicate...", "title=cov");
    setThreshold(PROB, 1000000);
    setOption("BlackBackground", true);
    run("Convert to Mask");
    getStatistics(area, mean);
    close("cov");
    return mean / 255;
}


// =============================================================================
function fixSep(d) {
    if (d == "") return d;
    if (!endsWith(d, File.separator)) return d + File.separator;
    return d;
}
