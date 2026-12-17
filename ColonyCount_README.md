# Counting microcolonies in Fiji

Two Fiji macros and a classifier, for counting bacterial microcolonies on
spotted-plate images and turning them into CFU/mL and surviving fractions.

    Count_Microcolonies.ijm    counts the plates
    Train_Classifier.ijm       builds a classifier for your own organisms
    colony_classifier.model    a classifier trained on seven organisms, to start from
 
Everything runs in Fiji. 

The counting macro classifies every spot image, shows you each one so you can
correct it by clicking, and writes out CFU/mL and the surviving fraction against
the first timepoint from the spot you choose per sample.

## Requirements

- **Fiji**, with **Trainable Weka Segmentation 4.0.0 or newer**. Help > Update...
  will bring you there. The supplied classifier was written with 4.0.0 and
  cannot be read by older versions - see the troubleshooting entry below.
- **4 GB of memory for Fiji**: Edit > Options > Memory & Threads, set 4000 MB,
  restart Fiji. The classifier needs it.
- About 8 s per image, so a 126-image plate takes twenty minutes of computing
  plus your correction time.

---

## Once, before you start

**Name the images so the macro can read them.**

    <"replicate">_<"timepoint">_d<"dilution">_Well<"well">.png

    eg. A1_T0_d-3_WellA01.png

The four parts can be in any order and anything else in the name is ignored, so
`Enterobacter_intestinihominis_isolate1_A1_T5_d-2_WellA01.png` is read correctly too. 
Subfolders are searched, so the folders your microscope writes are fine as they are.

An image whose name does not follow this is still counted - it just cannot be
placed in a dilution series, so it gets no CFU/mL and no surviving fraction.

**Give each image folder its own results folder.** A `counts.csv` written for a
different folder names images that are not there; those rows are ignored with a
warning, but it is confusing. The results folder must also be outside the image
folder, or the macro reads its own output back as images.

**Decide whether you need your own classifier.** Try the supplied one first. It
was trained on 20 image crops covering seven organisms at 0, 5 and 24 h:
*Enterobacter intestinihominis*, *Klebsiella oxytoca*, *Enterococcus faecalis*,
*Staphylococcus lugdunensis*, *Escherichia coli* BW25113 and UTI89, and
*Pseudomonas aeruginosa* PA14.

### Training your own: Train_Classifier.ijm

**Plugins > Macros > Run...** and choose `Train_Classifier.ijm`. It asks for your
image folder, somewhere to save the classifier, and how many images to use. Then it:

1. takes those images spread across your organisms, wells and timepoints,
   skipping the end dilutions, which are empty or overgrown;
2. halves them - the counting macro classifies at half size, and a classifier
   trained at the wrong scale is the one mistake that is invisible until the
   counts come out wrong;
3. cuts the most colony-rich square out of each and tiles them into one picture,
   `training_picture.tif`, so everything you paint goes into one classifier;
4. opens that picture in Trainable Weka Segmentation and leaves the
   instructions on screen while you work:

       draw on colonies            -> Add to class 1

       draw on agar, debris,
       bubbles, the spot edge      -> Add to class 2

       Train classifier, look at the overlay, correct, train again

       Save classifier

   Work across the whole picture, not one tile: each tile is a different
   organism, well or timepoint.
5. checks the classifier you saved and tells you whether it is usable - in
   particular whether class 1 really is the colonies. Painting the classes the
   other way round inverts every count, silently, and this is the check for it.

Point the counting macro at the `.model` file it reports.

---

## Counting: Count_Microcolonies.ijm

1. **Plugins > Macros > Run...** and choose `Count_Microcolonies.ijm`.
2. One dialog asks for the image folder, the classifier and a results folder,
   plus the spotted volume and the sensitivity, which are already filled in.
3. Wait while every image is classified.
4. The macro then shows you **every image**, one at a time, grouped by sample
   and ordered from the most concentrated spot to the most dilute. Nothing is
   judged countable or uncountable for you - you see them all.

   Each spot opens with the colonies it found marked as numbered yellow
   circles, so the last number is the running count, and the multipoint tool is
   active:

        click               add a colony it missed
        alt-click a point   remove something that is not a colony

   The dialog shows the whole series for context - what was found
   automatically, what you have corrected so far, and which spot is feeding
   CFU/mL - plus three boxes:

        Use this spot for CFU/mL   tick this on the ONE spot of the series
                                   the sample's CFU/mL should come from
        Unusable                   record no count for this spot
        Stop after this one        finish now; everything so far is saved

   A sample with no ticked spot still gets its counts; it just has no CFU/mL,
   and `samples.csv` says `no spot chosen for CFU`.

### Starting again, and carrying on

The dialog's last box, **Start again, ignoring results already in that folder**,
is ticked by default: every run begins from scratch, and the previous
`counts.csv`, `samples.csv` and `survival.csv` are renamed `*_previous.csv`
rather than deleted, so nothing is lost.

Untick it to carry on instead: images already classified are not classified
again, and images you have already corrected are not shown again.

### Stopping

All three tables are written after every image you correct, so stopping costs
nothing. **Stop after this one** is the clean way to finish early.

Note that **Esc and Cancel both stop an ImageJ macro immediately** - no warning,
no message, and the spot image is left open on screen. Esc is easy to hit by
accident while clicking on colonies. If the dialog disappears and no new one
arrives, that is what happened: close the leftover image and run the macro
again with the start-again box unticked. It carries on from the next image.

## What you get

    counts.csv     every image: automatic count, your corrected count, status
    samples.csv    one row per sample: the spot you ticked, with CFU/mL
    survival.csv   CFU/mL at each timepoint against the first one, and the fraction
    settings.csv   the volume, imaged fraction, classifier and settings used
    points/        colony positions, one csv per image, as corrected

`colonies` in counts.csv is your corrected count - the one to use.
`automatic_count` is what the macro found before you corrected it. The two
together are what you need when a reviewer asks how much of the counting was
automated.

    CFU/mL = colonies x 10^-dilution x 1000 / (volume spotted x fraction imaged)

Both numbers come from the dialog, because the macro cannot know either.

**The fraction of the spot imaged .** Unless the whole
spot is inside the image, the colonies counted represent only part of the
spotted volume, and CFU/mL is too low by that factor. Leave it at 1 only if the
spot edge is visible all the way round the image.

To measure it: image a spot at low magnification, measure the spot diameter and
the field of view in the same units, and divide the field area by the spot area.
A square field that sits wholly inside a round spot can cover at most 2/pi =
0.64 of it, so a fraction near 0.6 means the corners of the image almost touch
the spot edge, and a fraction above 0.64 means the image must extend beyond the
spot.

In the protocol this tool was written for, 5 microlitres are spotted and the
image covers 0.60 of the spot, so each image represents 5 x 0.60 = 3
microlitres and CFU/mL is the colony count times 333.3 times the dilution
factor.

Every run writes `settings.csv` into the results folder recording the volume,
the fraction, the resulting factor, the classifier used and the detection
settings, so a table can always be traced back to how it was produced.


Licence: see LICENSE.
