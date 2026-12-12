import AVFoundation
import UIKit

final class QrScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  private let onFinish: (String?, Bool, String?) -> Void
  private var captureSession: AVCaptureSession?
  private var previewLayer: AVCaptureVideoPreviewLayer?
  private var handled = false
  init(onFinish: @escaping (String?, Bool, String?) -> Void) {
    self.onFinish = onFinish
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    setupChrome()
    requestCameraAndStart()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    previewLayer?.frame = view.bounds
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    stopSession()
  }

  private func setupChrome() {
    hostContent(CameraOverlay(cancel: { [weak self] in self?.handleCancel() }))
  }

  private func requestCameraAndStart() {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      startCapture()
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        DispatchQueue.main.async {
          guard let self = self else { return }
          if granted {
            self.startCapture()
          } else {
            self.finish(content: nil, cancelled: false, error: AccountSessionLanguage.text(
              "请在系统设置中允许访问相机后再扫码",
              "Allow camera access in system settings to scan a code."
            ))
          }
        }
      }
    default:
      finish(content: nil, cancelled: false, error: AccountSessionLanguage.text(
        "相机权限未开启，请在系统设置中开启后重试",
        "Allow camera access in system settings and try again."
      ))
    }
  }

  private func startCapture() {
    guard let device = AVCaptureDevice.default(for: .video),
          let input = try? AVCaptureDeviceInput(device: device) else {
      finish(content: nil, cancelled: false, error: AccountSessionLanguage.text(
        "无法打开设备摄像头", "Could not open the device camera"
      ))
      return
    }
    let session = AVCaptureSession()
    guard session.canAddInput(input) else {
      finish(content: nil, cancelled: false, error: AccountSessionLanguage.text(
        "初始化相机输入失败", "Could not initialize the camera"
      ))
      return
    }
    session.addInput(input)

    let output = AVCaptureMetadataOutput()
    guard session.canAddOutput(output) else {
      finish(content: nil, cancelled: false, error: AccountSessionLanguage.text(
        "初始化二维码识别失败", "Could not initialize QR scanning"
      ))
      return
    }
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    if output.availableMetadataObjectTypes.contains(.qr) {
      output.metadataObjectTypes = [.qr]
    }

    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    layer.frame = view.bounds
    view.layer.insertSublayer(layer, at: 0)
    self.previewLayer = layer
    self.captureSession = session

    DispatchQueue.global(qos: .userInitiated).async {
      session.startRunning()
    }
  }

  private func stopSession() {
    if let session = captureSession, session.isRunning {
      DispatchQueue.global(qos: .userInitiated).async {
        session.stopRunning()
      }
    }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput metadataObjects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard !handled else { return }
    for obj in metadataObjects {
      if let qr = obj as? AVMetadataMachineReadableCodeObject,
         let val = qr.stringValue,
         !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        handled = true
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(.success)
        finish(content: val, cancelled: false, error: nil)
        return
      }
    }
  }

  @objc private func handleCancel() {
    guard !handled else { return }
    handled = true
    finish(content: nil, cancelled: true, error: nil)
  }

  private func finish(content: String?, cancelled: Bool, error: String?) {
    stopSession()
    dismiss(animated: true) { [onFinish] in
      onFinish(content, cancelled, error)
    }
  }
}
