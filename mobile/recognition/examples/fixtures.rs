fn main() {
    for (name, samples) in [
        ("silence", vec![0; 32000]),
        (
            "pulses",
            (0..48000)
                .map(|i| if i % 4000 < 24 { 12000 } else { 0 })
                .collect(),
        ),
    ] {
        let uri = openfy_recognition::signature(&samples).unwrap();
        std::fs::write(
            format!("../../tests/fixtures/recognition-{name}.txt"),
            format!("{uri}\n"),
        )
        .unwrap();
    }
}
