# STAR Protocols HTP Persistence assay

Here you can find the supporting files for our STAR Protocols paper: 
'Protocol for high-throughput quantification of antibiotic survival and persistence using automated microcolony imaging'

## Files in the repository

### Experiment
- 'PlateLayout.xlsx' provides a layout to easily store the order of the isolates in your freezer stock.

### Imaging 
- 'Job_HTP_persistence.bin', provides the job protocol we used for automated imaging of a spot plate in a 96-well format. 

### Image analysis
- 'ColonyCount_README.md' walks you through the image analysis and needed macros.
- 'Train_Classifier.ijm' is the macro that builds a classifier to count microcolonies from a subset of the data.
- 'colony_classifier.model' is an example of a classifier trained on our data.
- 'Count_Microcolonies.ijm' is the macro used to count the microcolonies.

## Example data
Download te example data from the releases page: https://github.com/Michielslab/STAR_Protocols_HTP_Persistence_assay/releases/tag/HTP_persistence_data
The Zip contains the microscopic images of spots with microcolonies, organized by species level (<'Species'>/<'Isolate'>/<'Replicate'>/<'Timepoint'>/<'image'>.png) 
It also contains a README file with information about the species and the organization of the subfolders.
