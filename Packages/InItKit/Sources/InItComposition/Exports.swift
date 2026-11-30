// The app links only InItComposition (see project.yml). Re-export what the app layer uses so there
// is a single copy of every module in the binary.
@_exported import InItConfiguration
@_exported import InItCore
@_exported import InItDesignSystem
@_exported import InItFeatures
@_exported import InItPersistence
