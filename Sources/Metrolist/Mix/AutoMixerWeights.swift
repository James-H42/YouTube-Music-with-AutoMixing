// Written by Tools/ml/train_automixer.py. Do not edit by hand. Order of AutoMixer.names.
extension AutoMixer {
    /// Learned from 45 blends.
    static let weights: [Double] = [
        0.6725, // aLeft5
        0.5085, // aLeft10
        -2.6045, // aLeft30
        -2.7602, // aLeft90
        -0.1427, // aLeftShare
        0.7576, // aTooLate
        0.4291, // aSection
        0.2452, // aPhrase4
        -0.4918, // aPhrase8
        0.2348, // aLevel
        1.3869, // aLevelDrop
        -1.5545, // aLow
        -0.5708, // aLowDrop
        0.1013, // aLost
        0.1687, // bRoom
        -0.5620, // bIn15
        -0.7455, // bIn30
        -2.5872, // bIn60
        -0.6555, // bInShare
        0.1409, // bSection
        -0.3095, // bPhrase4
        0.2667, // bPhrase8
        2.3006, // bLevel
        0.4287, // bLevelRise
        -1.2231, // bLow
        1.0312, // bLowRise
        -1.0408, // bSkipped
        -0.2112, // match
        -0.1719, // matchStrong
        -0.4624, // matchNext
        0.9648, // harmonyBefore
        0.3099, // harmonyAfter
        -0.1181, // tone
        0.4851, // levelStep
        -0.2794, // lowGap
    ]
    /// Learned from 28 drops.
    static let dropWeights: [Double] = [
        0.0754, // aLeft5
        -0.2443, // aLeft10
        -0.4060, // aLeft30
        -0.3329, // aLeft90
        -0.7728, // aLeftShare
        0.1314, // aTooLate
        0.0691, // aSection
        -0.1507, // aPhrase4
        0.3699, // aPhrase8
        -0.1972, // aLevel
        1.7865, // aLevelDrop
        -0.7733, // aLow
        -0.0747, // aLowDrop
        -0.5834, // aLost
        0.0000, // bRoom
        0.0000, // bIn15
        0.0000, // bIn30
        0.0000, // bIn60
        0.0000, // bInShare
        0.0000, // bSection
        0.0000, // bPhrase4
        0.0000, // bPhrase8
        0.0000, // bLevel
        0.0000, // bLevelRise
        0.0000, // bLow
        0.0000, // bLowRise
        0.0000, // bSkipped
        -0.0000, // match
        0.0000, // matchStrong
        -0.1150, // matchNext
        0.0000, // harmonyBefore
        -0.4082, // harmonyAfter
        -0.0728, // tone
        -0.5087, // levelStep
        -0.5991, // lowGap
    ]
}
