unit umboardmain;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Types, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls, Grids, fpjson, jsonparser, imagefilters,
  mmpcommon, ummpprotocol, ummpappbase, ummpaibridge;

type
  TBoardSegment = record
    SegmentId: string;
    OrderIdx: Integer;
    DurationSec: Integer;
    OpeningAssetId: string;
    OpeningUri: string;
    ClosingAssetId: string;
    ClosingUri: string;
    DialogueText: string;
    NotesText: string;
  end;

  TSceneBoard = record
    BoardId: string;
    SceneId: string;
    OrderIdx: Integer;
    Heading: string;
    DurationSec: Integer;
    OpeningAssetId: string;
    OpeningUri: string;
    ClosingAssetId: string;
    ClosingUri: string;
    DialogueText: string;
    DirectionNotes: string;
    Status: string; // generated | approved | rejected | edited
    Segments: array of TBoardSegment;
  end;

  TScriptScene = record
    SceneId: string;
    OrderIdx: Integer;
    Heading: string;
    DurationSec: Integer;
    DialogueText: string;
    ActionText: string;
    DirectionNotes: string;
    Location: string;
    TimeOfDay: string;
    Mood: string;
  end;
  TScriptScenes = array of TScriptScene;

  TMboardMainForm = class(TForm)
  private
    FAi: TMmpAiBridge;
    FProd: TMmpProduction;
    FProj: TMmpProjectRef;
    FScriptProj: TMmpProjectRef;
    FVisualProj: TMmpProjectRef;
    FProjectDir: string;
    FCurrentRevId: string;
    FScriptRevId: string;
    FVisualRevId: string;
    FBoards: array of TSceneBoard;
    FScriptScenes: TScriptScenes;
    FBoardIndexByRow: array of Integer;
    FSelectedBoard: Integer;

    FHeaderProdLabel: TLabel;
    FHeaderSourceLabel: TLabel;
    FBoardsGrid: TStringGrid;
    FSegmentsGrid: TStringGrid;
    FOpenImg: TImage;
    FCloseImg: TImage;
    FOpenFrameLabel: TLabel;
    FCloseFrameLabel: TLabel;
    FDurEdit: TEdit;
    FDialogueMemo: TMemo;
    FNotesMemo: TMemo;
    FLogMemo: TMemo;
    FStatusLabel: TLabel;
    FBtnApply: TButton;
    FBtnApprove: TButton;
    FBtnSubdiv: TButton;

    FHeadlessError: string;
    procedure BuildUI;
    procedure LogMsg(const Msg: string);
    procedure Notify(const Msg: string; Kind: TMsgDlgType);
    function SaveBoardsDraft: Boolean;
    procedure RefreshSourceProjects;
    procedure LoadProductionAndRevision(const ProdRoot, ProjId, RevId: string);
    procedure LoadBoardsFromRevision(const RevId: string);
    function ScriptFilePath: string;
    function ReadScriptScenes(out Scenes: TScriptScenes; out ErrMsg: string): Boolean;
    function ReadVisualEntities(const Rev: TMmpRevisionInfo): TJSONObject;
    function BuildSceneReferenceSheet(const SceneId: string;
      const VisualRev: TMmpRevisionInfo; Entities: TJSONArray;
      const OutputFile: string; out ReferenceNotes: string): Boolean;
    procedure GenerateSceneImage(const Scene: TScriptScene;
      const VisualRev: TMmpRevisionInfo; Entities: TJSONArray);
    procedure RefreshBoardsGrid(KeepSelection: Boolean = True);
    procedure RefreshSelectedBoard(SceneRow: Integer);
    procedure RefreshSegmentsGrid;
    function BoardsToJson: string;
    function AllBoardsApproved: Boolean;
    function BuildCascadeOperations(out OpsJson, AffectedCsv: string): Integer;
    procedure SaveRevision(const NewState, ChangeEventId: string);

    procedure OnAiConfigClick(Sender: TObject);
    procedure OnGenerateFromSourcesClick(Sender: TObject);
    procedure OnSubdivideClick(Sender: TObject);
    procedure OnApplyEditClick(Sender: TObject);
    procedure OnApproveBoardClick(Sender: TObject);
    procedure OnPublishClick(Sender: TObject);
    procedure OnEmitCascadeClick(Sender: TObject);
    procedure OnBoardsGridSelection(Sender: TObject; aCol, aRow: Integer);
  public
    { Executa os estagios pendentes da transacao de cascata (MScript ->
      MVisual -> MBoard). Summary descreve o resultado de cada estagio. }
    function ContinueCascade(const TxId: string; out Summary: string): Boolean;
    constructor Create(TheOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  mboardMainForm: TMboardMainForm;
  GMBoardHeadless: Boolean = False;

{ mboard --headless --resume-transaction <tx>: retoma a cascata sem janela. }
function RunMBoardHeadlessResume(const Args: TMMLaunchArgs): Integer;

implementation

constructor TMboardMainForm.Create(TheOwner: TComponent);
var
  ProdRoot, ProjId, RevId, MMenuVer, ProdId: string;
begin
  inherited CreateNew(TheOwner, 1);
  Randomize;
  Caption := 'MBoard - Storyboard e Sincronizacao (MaurinMovie)';
  Width := 1220;
  Height := 760;
  Position := poScreenCenter;
  Constraints.MinWidth := 940;
  Constraints.MinHeight := 620;

  FAi := TMmpAiBridge.Create('MBoard');
  FSelectedBoard := -1;
  BuildUI;

  ParseAppLaunchContext(ProdRoot, ProjId, RevId, MMenuVer, ProdId);
  LogMsg('MBoard v' + MMP_EXECUTABLE_VERSION + ' iniciado (openai_core + openai_image) | MMenu v' +
    MMenuVer + ' | Projeto: ' + ProjId);
  if ProdRoot <> '' then
    LoadProductionAndRevision(ProdRoot, ProjId, RevId);
end;

destructor TMboardMainForm.Destroy;
begin
  FAi.Free;
  inherited Destroy;
end;

procedure TMboardMainForm.BuildUI;
var
  Head, Sidebar, Bottom, DetailPanel: TPanel;
  PC: TPageControl;
  TabBoard, TabSegs, TabLog: TTabSheet;
  BtnAiCfg, BtnGen, BtnPublish, BtnCascade: TButton;
  L: TLabel;
begin
  Head := TPanel.Create(Self);
  Head.Parent := Self;
  Head.Align := alTop; MmpPrepareAligned(Head);
  Head.Height := 68;
  Head.BevelOuter := bvNone;
  Head.Color := $003A3028;
  Head.ParentBackground := False;

  L := TLabel.Create(Self);
  L.Parent := Head;
  L.Caption := 'MaurinMovie  |  3 - MBoard';
  L.Font.Size := 16;
  L.Font.Style := [fsBold];
  L.Font.Color := clWhite;
  L.SetBounds(16, 10, 320, 26);

  FHeaderProdLabel := TLabel.Create(Self);
  FHeaderProdLabel.Parent := Head;
  FHeaderProdLabel.Caption := 'Nenhuma producao carregada';
  FHeaderProdLabel.Font.Color := clWhite;
  FHeaderProdLabel.Font.Style := [fsBold];
  FHeaderProdLabel.SetBounds(340, 12, 420, 20);

  FHeaderSourceLabel := TLabel.Create(Self);
  FHeaderSourceLabel.Parent := Head;
  FHeaderSourceLabel.Caption := 'Fontes: MScript (-) | MVisual (-)';
  FHeaderSourceLabel.Font.Color := $0099E6FF;
  FHeaderSourceLabel.SetBounds(340, 36, 460, 18);

  BtnAiCfg := TButton.Create(Self);
  BtnAiCfg.Parent := Head;
  BtnAiCfg.Caption := 'Alterar no MMenu...';
  BtnAiCfg.Anchors := [akTop, akRight];
  BtnAiCfg.SetBounds(1082, 17, 122, 34);
  BtnAiCfg.OnClick := @OnAiConfigClick;

  BtnPublish := TButton.Create(Self);
  BtnPublish.Parent := Head;
  BtnPublish.Caption := 'Publicar Revisao';
  BtnPublish.Anchors := [akTop, akRight];
  BtnPublish.SetBounds(934, 17, 140, 34);
  BtnPublish.OnClick := @OnPublishClick;

  BtnCascade := TButton.Create(Self);
  BtnCascade.Parent := Head;
  BtnCascade.Caption := 'Aprovar e Cascata';
  BtnCascade.Anchors := [akTop, akRight];
  BtnCascade.SetBounds(782, 17, 144, 34);
  BtnCascade.OnClick := @OnEmitCascadeClick;

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom; MmpPrepareAligned(Bottom);
  Bottom.Height := 34;
  Bottom.BevelOuter := bvLowered;

  FStatusLabel := TLabel.Create(Self);
  FStatusLabel.Parent := Bottom;
  FStatusLabel.SetBounds(12, 9, 1100, 18);
  FStatusLabel.Caption := 'Pronto.';

  Sidebar := TPanel.Create(Self);
  Sidebar.Parent := Self;
  Sidebar.Align := alLeft; MmpPrepareAligned(Sidebar);
  Sidebar.Width := 255;
  Sidebar.BevelOuter := bvNone;
  Sidebar.Color := $00EFEFEF;
  Sidebar.ParentBackground := False;

  BtnGen := TButton.Create(Self);
  BtnGen.Parent := Sidebar;
  BtnGen.Caption := 'Etapa 1: Gerar Storyboard';
  BtnGen.SetBounds(12, 14, 231, 34);
  BtnGen.OnClick := @OnGenerateFromSourcesClick;

  FBtnSubdiv := TButton.Create(Self);
  FBtnSubdiv.Parent := Sidebar;
  FBtnSubdiv.Caption := 'Etapa 2: Subdividir Cena...';
  FBtnSubdiv.SetBounds(12, 58, 231, 34);
  FBtnSubdiv.OnClick := @OnSubdivideClick;

  FBtnApprove := TButton.Create(Self);
  FBtnApprove.Parent := Sidebar;
  FBtnApprove.Caption := 'Aprovar Cena Selecionada';
  FBtnApprove.SetBounds(12, 100, 231, 34);
  FBtnApprove.OnClick := @OnApproveBoardClick;

  L := TLabel.Create(Self);
  L.Parent := Sidebar;
  L.WordWrap := True;
  L.Caption := 'Regra de continuidade:' + LineEnding +
    'O quadro final do segmento i referencia exatamente o mesmo asset_id do quadro inicial do segmento i+1.';
  L.SetBounds(12, 154, 231, 74);

  PC := TPageControl.Create(Self);
  PC.Parent := Self;
  PC.Align := alClient; MmpPrepareAligned(PC);

  TabBoard := TTabSheet.Create(PC); TabBoard.PageControl := PC; MmpPrepareTabSheet(TabBoard); TabBoard.Caption := 'Quadros && Edicao';
  TabSegs := TTabSheet.Create(PC); TabSegs.PageControl := PC; MmpPrepareTabSheet(TabSegs); TabSegs.Caption := 'Segmentos && Continuidade';
  TabLog := TTabSheet.Create(PC); TabLog.PageControl := PC; MmpPrepareTabSheet(TabLog); TabLog.Caption := 'Log Operacional';

  FBoardsGrid := TStringGrid.Create(Self);
  FBoardsGrid.Parent := TabBoard;
  FBoardsGrid.Align := alTop; MmpPrepareAligned(FBoardsGrid);
  FBoardsGrid.Height := 190;
  FBoardsGrid.FixedCols := 0;
  FBoardsGrid.FixedRows := 1;
  FBoardsGrid.ColCount := 6;
  FBoardsGrid.RowCount := 2;
  FBoardsGrid.Options := FBoardsGrid.Options + [goRowSelect, goColSizing];
  FBoardsGrid.Cells[0, 0] := 'Cena ID';
  FBoardsGrid.Cells[1, 0] := 'Cabecalho';
  FBoardsGrid.Cells[2, 0] := 'Dur (s)';
  FBoardsGrid.Cells[3, 0] := 'Segmentos';
  FBoardsGrid.Cells[4, 0] := 'Status';
  FBoardsGrid.Cells[5, 0] := 'Board ID';
  FBoardsGrid.ColWidths[0] := 178;
  FBoardsGrid.ColWidths[1] := 275;
  FBoardsGrid.ColWidths[2] := 70;
  FBoardsGrid.ColWidths[3] := 85;
  FBoardsGrid.ColWidths[4] := 105;
  FBoardsGrid.ColWidths[5] := 178;

  DetailPanel := TPanel.Create(Self);
  DetailPanel.Parent := TabBoard;
  DetailPanel.Align := alClient; MmpPrepareAligned(DetailPanel);
  DetailPanel.BevelOuter := bvNone;

  FOpenFrameLabel := TLabel.Create(Self);
  FOpenFrameLabel.Parent := DetailPanel;
  FOpenFrameLabel.Font.Style := [fsBold];
  FOpenFrameLabel.SetBounds(12, 8, 270, 18);
  FOpenImg := TImage.Create(Self); FOpenImg.Parent := DetailPanel; FOpenImg.Stretch := True; FOpenImg.Proportional := True;
  FOpenImg.SetBounds(12, 28, 280, 160);

  FCloseFrameLabel := TLabel.Create(Self);
  FCloseFrameLabel.Parent := DetailPanel;
  FCloseFrameLabel.Font.Style := [fsBold];
  FCloseFrameLabel.SetBounds(308, 8, 270, 18);
  FCloseImg := TImage.Create(Self); FCloseImg.Parent := DetailPanel; FCloseImg.Stretch := True; FCloseImg.Proportional := True;
  FCloseImg.SetBounds(308, 28, 280, 160);

  L := TLabel.Create(Self); L.Parent := DetailPanel; L.Caption := 'Duracao (s):'; L.SetBounds(604, 10, 90, 18);
  FDurEdit := TEdit.Create(Self); FDurEdit.Parent := DetailPanel; FDurEdit.SetBounds(696, 6, 80, 24);

  FBtnApply := TButton.Create(Self); FBtnApply.Parent := DetailPanel;
  FBtnApply.Caption := 'Salvar Ajuste (Rascunho)'; FBtnApply.SetBounds(604, 40, 190, 30);
  FBtnApply.OnClick := @OnApplyEditClick;

  L := TLabel.Create(Self); L.Parent := DetailPanel; L.Caption := 'Falas / Acao da cena:'; L.SetBounds(12, 198, 200, 18);
  FDialogueMemo := TMemo.Create(Self); FDialogueMemo.Parent := DetailPanel;
  FDialogueMemo.ScrollBars := ssVertical; FDialogueMemo.SetBounds(12, 218, 430, 175);

  L := TLabel.Create(Self); L.Parent := DetailPanel; L.Caption := 'Orientacoes de ambiente e camera:'; L.SetBounds(456, 198, 250, 18);
  FNotesMemo := TMemo.Create(Self); FNotesMemo.Parent := DetailPanel;
  FNotesMemo.ScrollBars := ssVertical; FNotesMemo.SetBounds(456, 218, 430, 175);

  FSegmentsGrid := TStringGrid.Create(Self);
  FSegmentsGrid.Parent := TabSegs;
  FSegmentsGrid.Align := alClient; MmpPrepareAligned(FSegmentsGrid);
  FSegmentsGrid.FixedCols := 0;
  FSegmentsGrid.FixedRows := 1;
  FSegmentsGrid.ColCount := 6;
  FSegmentsGrid.RowCount := 2;
  FSegmentsGrid.Options := FSegmentsGrid.Options + [goRowSelect, goColSizing];
  FSegmentsGrid.Cells[0, 0] := 'Segment ID';
  FSegmentsGrid.Cells[1, 0] := 'Ordem';
  FSegmentsGrid.Cells[2, 0] := 'Dur (s)';
  FSegmentsGrid.Cells[3, 0] := 'Asset Inicial';
  FSegmentsGrid.Cells[4, 0] := 'Asset Final';
  FSegmentsGrid.Cells[5, 0] := 'Notas';
  FSegmentsGrid.ColWidths[0] := 130;
  FSegmentsGrid.ColWidths[1] := 60;
  FSegmentsGrid.ColWidths[2] := 70;
  FSegmentsGrid.ColWidths[3] := 160;
  FSegmentsGrid.ColWidths[4] := 160;
  FSegmentsGrid.ColWidths[5] := 260;

  FLogMemo := TMemo.Create(Self);
  FLogMemo.Parent := TabLog;
  FLogMemo.Align := alClient; MmpPrepareAligned(FLogMemo);
  FLogMemo.ReadOnly := True;
  FLogMemo.ScrollBars := ssBoth;

  FBoardsGrid.OnSelection := @OnBoardsGridSelection;
  RefreshSelectedBoard(0);
end;

procedure TMboardMainForm.LogMsg(const Msg: string);
begin
  if FLogMemo <> nil then
    FLogMemo.Lines.Add('[' + FormatDateTime('hh:nn:ss', Now) + '] ' + Msg);
  if FStatusLabel <> nil then
    FStatusLabel.Caption := Msg;
  if FProd.Loaded then
    MmpLogAppOperation(FProd.RootDir, FProd.ProductionId, 'MBoard', Msg, FCurrentRevId);
end;

procedure TMboardMainForm.LoadProductionAndRevision(const ProdRoot, ProjId, RevId: string);
var
  ErrMsg, PreviousRoot, PreviousProjectId: string;
  ScriptLoaded: Boolean;
begin
  PreviousRoot := FProd.RootDir;
  PreviousProjectId := FProj.ProjectId;
  if not ResolveAppProject(ProdRoot, 3, ProjId, RevId, FProd, FProj,
    FProjectDir, FCurrentRevId, ErrMsg) then
  begin
    Notify(ErrMsg, mtError);
    Exit;
  end;

  FAi.LoadForProduction(FProd.RootDir);
  FindProjectByApp(FProd, 1, FScriptProj);
  FindProjectByApp(FProd, 2, FVisualProj);
  FScriptRevId := FScriptProj.ActiveRevision;
  FVisualRevId := FVisualProj.ActiveRevision;

  FHeaderProdLabel.Caption := FProd.Title + '  (' + FProd.ProductionId + ')';
  FHeaderSourceLabel.Caption := Format('Fontes: MScript (%s) | MVisual (%s) | MBoard: %s',
    [FScriptRevId, FVisualRevId, FCurrentRevId]);

  ScriptLoaded := ReadScriptScenes(FScriptScenes, ErrMsg);
  LoadBoardsFromRevision(FCurrentRevId);
  RefreshBoardsGrid(SameFileName(PreviousRoot, FProd.RootDir) and
    SameText(PreviousProjectId, FProj.ProjectId));
  if not ScriptLoaded then
    LogMsg('Producao carregada. ' + ErrMsg)
  else if (Length(FBoards) = 0) and (Length(FScriptScenes) > 0) then
    LogMsg('Cenas do roteiro carregadas. Para criar os quadros, clique em Etapa 1: Gerar Storyboard.')
  else
    LogMsg('Producao carregada em MBoard.');
end;

function TMboardMainForm.ScriptFilePath: string;
begin
  if (FScriptProj.ProjectFilePath = '') or (FScriptRevId = '') then Exit('');
  Result := ExtractFilePath(FScriptProj.ProjectFilePath) + 'revisions' + PathDelim +
    FScriptRevId + PathDelim + 'scripts' + PathDelim + 'roteiro.json';
end;

function TMboardMainForm.ReadScriptScenes(out Scenes: TScriptScenes;
  out ErrMsg: string): Boolean;
var
  Path, Content: string;
  Data, SceneData: TJSONData;
  Items: TJSONArray;
  Item: TJSONObject;
  I, Count: Integer;
begin
  Result := False;
  Scenes := nil;
  Path := ScriptFilePath;
  ErrMsg := 'Roteiro nao encontrado em MScript @ ' + FScriptRevId + '.';
  if (Path = '') or (not ReadTextFileUtf8(Path, Content)) then Exit;

  ErrMsg := 'Nao foi possivel ler as cenas do roteiro de MScript @ ' + FScriptRevId + '.';
  try
    Data := GetJSON(Content);
  except
    on E: EParserError do Exit;
  end;
  try
    if not (Data is TJSONObject) then Exit;
    SceneData := TJSONObject(Data).Find('scenes');
    if not (SceneData is TJSONArray) then Exit;
    Items := TJSONArray(SceneData);
    SetLength(Scenes, Items.Count);
    Count := 0;
    for I := 0 to Items.Count - 1 do
    begin
      if not (Items.Items[I] is TJSONObject) then Continue;
      Item := TJSONObject(Items.Items[I]);
      Scenes[Count].SceneId := Item.Get('scene_id', '');
      if Scenes[Count].SceneId = '' then Continue;
      Scenes[Count].OrderIdx := Item.Get('sequence', I + 1);
      Scenes[Count].Heading := Item.Get('heading', '');
      Scenes[Count].DurationSec := Item.Get('estimated_duration', 30);
      Scenes[Count].DialogueText := Item.Get('dialogue_text', '');
      Scenes[Count].ActionText := Item.Get('action', '');
      Scenes[Count].DirectionNotes := Item.Get('direction_notes', Scenes[Count].ActionText);
      Scenes[Count].Location := Item.Get('location_ref', '');
      Scenes[Count].TimeOfDay := Item.Get('time_of_day', '');
      Scenes[Count].Mood := Item.Get('mood', '');
      Inc(Count);
    end;
    SetLength(Scenes, Count);
    ErrMsg := '';
    Result := True;
  finally
    Data.Free;
  end;
end;

procedure TMboardMainForm.LoadBoardsFromRevision(const RevId: string);
var
  Path, Content: string;
  Data: TJSONData;
  Obj, BObj, SObj: TJSONObject;
  BArr, SArr: TJSONArray;
  I, J: Integer;
begin
  SetLength(FBoards, 0);
  { ajustes ainda nao publicados ficam no rascunho (work/draft) }
  Path := MmpDraftFilePath(FProjectDir, 'storyboard/scenes.json');
  if FileExists(Path) then
    LogMsg('Rascunho nao publicado restaurado (work/draft).')
  else
    Path := IncludeTrailingPathDelimiter(FProjectDir) + 'revisions' + PathDelim +
      RevId + PathDelim + 'storyboard' + PathDelim + 'scenes.json';
  if not FileExists(Path) then Exit;
  if not ReadTextFileUtf8(Path, Content) then Exit;
  Data := GetJSON(Content);
  if not (Data is TJSONObject) then begin Data.Free; Exit; end;
  Obj := TJSONObject(Data);
  try
    if Obj.Find('scene_boards') is TJSONArray then
    begin
      BArr := TJSONArray(Obj.Find('scene_boards'));
      SetLength(FBoards, BArr.Count);
      for I := 0 to BArr.Count - 1 do
      begin
        BObj := TJSONObject(BArr.Items[I]);
        FBoards[I].BoardId := BObj.Get('board_id', '');
        FBoards[I].SceneId := BObj.Get('scene_id', '');
        FBoards[I].OrderIdx := BObj.Get('order', I + 1);
        FBoards[I].Heading := BObj.Get('heading', '');
        FBoards[I].DurationSec := BObj.Get('estimated_duration_seconds', 30);
        FBoards[I].OpeningAssetId := BObj.Get('opening_asset_id', '');
        FBoards[I].OpeningUri := BObj.Get('opening_uri', '');
        FBoards[I].ClosingAssetId := BObj.Get('closing_asset_id', '');
        FBoards[I].ClosingUri := BObj.Get('closing_uri', '');
        FBoards[I].DialogueText := BObj.Get('dialogue', '');
        FBoards[I].DirectionNotes := BObj.Get('direction_notes', '');
        FBoards[I].Status := BObj.Get('status', 'generated');

        if BObj.Find('segments') is TJSONArray then
        begin
          SArr := TJSONArray(BObj.Find('segments'));
          SetLength(FBoards[I].Segments, SArr.Count);
          for J := 0 to SArr.Count - 1 do
          begin
            SObj := TJSONObject(SArr.Items[J]);
            FBoards[I].Segments[J].SegmentId := SObj.Get('segment_id', '');
            FBoards[I].Segments[J].OrderIdx := SObj.Get('order', J + 1);
            FBoards[I].Segments[J].DurationSec := SObj.Get('duration_seconds', 15);
            FBoards[I].Segments[J].OpeningAssetId := SObj.Get('opening_asset_id', '');
            FBoards[I].Segments[J].OpeningUri := SObj.Get('opening_uri', '');
            FBoards[I].Segments[J].ClosingAssetId := SObj.Get('closing_asset_id', '');
            FBoards[I].Segments[J].ClosingUri := SObj.Get('closing_uri', '');
            FBoards[I].Segments[J].DialogueText := SObj.Get('dialogue', '');
            FBoards[I].Segments[J].NotesText := SObj.Get('direction_notes', '');
          end;
        end;
      end;
    end;
  finally
    Obj.Free;
  end;
end;

function TMboardMainForm.ReadVisualEntities(const Rev: TMmpRevisionInfo): TJSONObject;
var
  Path, Content: string;
  Data: TJSONData;
  Artifact: TMmpArtifactRef;
begin
  Result := nil;
  Path := ExtractFilePath(Rev.ManifestPath) + 'indexes' + PathDelim + 'entities.json';
  for Artifact in Rev.Artifacts do
    if SameText(NormalizeRelPath(Artifact.Uri), 'indexes/entities.json') and
       (Artifact.ResolvedPath <> '') then
    begin
      Path := Artifact.ResolvedPath;
      Break;
    end;
  if not FileExists(Path) then Exit;
  if not ReadTextFileUtf8(Path, Content) then
    raise Exception.Create('Nao foi possivel ler o indice de imagens do MVisual.');
  Data := GetJSON(Content);
  if (Data is TJSONObject) and (TJSONObject(Data).Find('entities') is TJSONArray) then
    Exit(TJSONObject(Data));
  Data.Free;
  raise Exception.Create('Indice de imagens do MVisual invalido.');
end;

function TMboardMainForm.BuildSceneReferenceSheet(const SceneId: string;
  const VisualRev: TMmpRevisionInfo; Entities: TJSONArray;
  const OutputFile: string; out ReferenceNotes: string): Boolean;
const
  ViewKeys: array[0..3] of string = ('front_uri', 'back_uri', 'right_uri', 'left_uri');
  ViewNames: array[0..3] of string = ('frente', 'costas', 'direita', 'esquerda');
var
  Files: TStringList;
  EntityData: TJSONEnum;
  Entity: TJSONObject;
  Artifact: TMmpArtifactRef;
  Id, SceneIds, EntityName, Kind: string;
  Picture: TPicture;
  Bitmap: TBitmap;
  Png: TPortableNetworkGraphic;
  I, J, Columns, Rows, CellSize, X, Y, W, H: Integer;
  Scale: Double;

  procedure AddReference(const RelUri, Caption: string);
  var
    FileName: string;
    Ref: TMmpArtifactRef;
  begin
    if RelUri = '' then Exit;
    if not IsSafeRelativePath(RelUri) then
      raise Exception.Create('Caminho de referencia visual invalido.');
    FileName := ExtractFilePath(VisualRev.ManifestPath) +
      StringReplace(NormalizeRelPath(RelUri), '/', PathDelim, [rfReplaceAll]);
    for Ref in VisualRev.Artifacts do
      if SameText(NormalizeRelPath(Ref.Uri), NormalizeRelPath(RelUri)) and
         (Ref.ResolvedPath <> '') then
      begin
        FileName := Ref.ResolvedPath;
        Break;
      end;
    if not FileExists(FileName) then
      raise Exception.Create('Referencia visual ausente: ' + RelUri);
    if Files.IndexOf(FileName) >= 0 then Exit;
    Files.Add(FileName);
    ReferenceNotes := ReferenceNotes + LineEnding + IntToStr(Files.Count) + '. ' + Caption;
  end;

begin
  ReferenceNotes := '';
  Files := TStringList.Create;
  try
    if Entities <> nil then
      for EntityData in Entities do
      begin
        if not (EntityData.Value is TJSONObject) then Continue;
        Entity := TJSONObject(EntityData.Value);
        SceneIds := Entity.Get('scenes_csv', '');
        for Id in SceneIds.Split([',']) do
        begin
          if not SameText(Trim(Id), SceneId) then Continue;
          EntityName := Entity.Get('name', Entity.Get('entity_id', ''));
          Kind := Entity.Get('kind', '');
          for J := Low(ViewKeys) to High(ViewKeys) do
            AddReference(Entity.Get(ViewKeys[J], ''),
              EntityName + ' (' + Kind + ', ' + ViewNames[J] + ')');
          Break;
        end;
      end;
    for Artifact in VisualRev.Artifacts do
      if SameText(Artifact.SceneId, SceneId) and
         (Pos('image/', LowerCase(Artifact.MimeType)) = 1) then
        AddReference(Artifact.Uri, 'Referencia de cena ' + ExtractFileName(Artifact.Uri));

    Result := Files.Count > 0;
    if not Result then Exit;
    Columns := Ceil(Sqrt(Files.Count));
    Rows := (Files.Count + Columns - 1) div Columns;
    CellSize := Min(260, 2048 div Max(Columns, Rows));
    Picture := TPicture.Create;
    Bitmap := TBitmap.Create;
    Png := TPortableNetworkGraphic.Create;
    try
      Bitmap.SetSize(Columns * CellSize, Rows * CellSize);
      Bitmap.Canvas.Brush.Color := clWhite;
      Bitmap.Canvas.FillRect(0, 0, Bitmap.Width, Bitmap.Height);
      for I := 0 to Files.Count - 1 do
      begin
        Picture.LoadFromFile(Files[I]);
        if (Picture.Width = 0) or (Picture.Height = 0) then
          raise Exception.Create('Referencia visual vazia: ' + ExtractFileName(Files[I]));
        Scale := Min((CellSize - 12) / Picture.Width, (CellSize - 28) / Picture.Height);
        W := Max(1, Trunc(Picture.Width * Scale));
        H := Max(1, Trunc(Picture.Height * Scale));
        X := (I mod Columns) * CellSize;
        Y := (I div Columns) * CellSize;
        Bitmap.Canvas.TextOut(X + 6, Y + 4, IntToStr(I + 1));
        Inc(X, (CellSize - W) div 2);
        Inc(Y, 22 + (CellSize - 28 - H) div 2);
        Bitmap.Canvas.StretchDraw(Types.Rect(X, Y, X + W, Y + H), Picture.Graphic);
      end;
      Png.Assign(Bitmap);
      Png.SaveToFile(OutputFile);
    finally
      Png.Free;
      Bitmap.Free;
      Picture.Free;
    end;
  finally
    Files.Free;
  end;
end;

procedure TMboardMainForm.GenerateSceneImage(const Scene: TScriptScene;
  const VisualRev: TMmpRevisionInfo; Entities: TJSONArray);
var
  Board, PreviousBoard: TSceneBoard;
  Index, LastSegment: Integer;
  FrameId, RelUri, OutputFile, SheetFile, ReferenceNotes, Prompt, Err: string;
  IsNew, HasReferences, Saved: Boolean;
  Image: TPortableNetworkGraphic;
begin
  Board := Default(TSceneBoard);
  Index := 0;
  while (Index < Length(FBoards)) and not SameText(FBoards[Index].SceneId, Scene.SceneId) do
    Inc(Index);
  IsNew := Index = Length(FBoards);
  if IsNew then
  begin
    Board.BoardId := GenerateMmpId('brd');
    Board.SceneId := Scene.SceneId;
    Board.OrderIdx := Scene.OrderIdx;
    Board.Heading := Scene.Heading;
    Board.DurationSec := Scene.DurationSec;
    Board.DialogueText := Scene.DialogueText;
    Board.DirectionNotes := Scene.DirectionNotes;
  end
  else
    Board := FBoards[Index];

  FrameId := GenerateMmpId('a_scene');
  RelUri := 'images/quadros/' + FrameId + '.png';
  OutputFile := MmpDraftFilePath(FProjectDir, RelUri);
  if not ForceDirectories(ExtractFileDir(OutputFile)) then
    raise Exception.Create('Nao foi possivel criar a pasta de quadros.');
  SheetFile := OutputFile + '.referencias.png';
  Saved := False;
  try
    HasReferences := BuildSceneReferenceSheet(Scene.SceneId, VisualRev, Entities,
      SheetFile, ReferenceNotes);
    if not HasReferences then SheetFile := '';
    Prompt := 'Crie uma unica imagem cinematografica de storyboard para a cena abaixo. ' +
      'Mostre o momento que melhor representa a acao e o sentido das falas. ' +
      'Componha um unico quadro, sem grade, legendas, baloes de fala ou texto sobreposto.' + LineEnding +
      'Cena: ' + Board.Heading + LineEnding +
      'Local: ' + Scene.Location + LineEnding +
      'Horario: ' + Scene.TimeOfDay + LineEnding +
      'Clima: ' + Scene.Mood + LineEnding +
      'Acao do roteiro: ' + Scene.ActionText + LineEnding +
      'Falas: ' + Board.DialogueText + LineEnding +
      'Orientacoes de ambiente e camera: ' + Board.DirectionNotes;
    if HasReferences then
      Prompt := Prompt + LineEnding +
        'Use a prancha numerada como referencia de personagens, figurinos, objetos e cenarios. ' +
        'Preserve a identidade visual das referencias aplicaveis e componha a cena, sem copiar a prancha.' +
        ReferenceNotes;
    if not FAi.GenerateImage(Prompt, OutputFile, Err, '', 0, 0, SheetFile, HasReferences) then
      raise Exception.Create(Err);

    Image := TPortableNetworkGraphic.Create;
    try
      Image.LoadFromFile(OutputFile);
      if Image.Empty then raise Exception.Create('O provedor retornou uma imagem vazia.');
    finally
      Image.Free;
    end;

    Board.OpeningAssetId := FrameId;
    Board.ClosingAssetId := FrameId;
    Board.OpeningUri := RelUri;
    Board.ClosingUri := RelUri;
    if not SameText(Board.Status, 'edited') then Board.Status := 'generated';
    Board.Segments := Copy(Board.Segments);
    if Length(Board.Segments) = 0 then
    begin
      SetLength(Board.Segments, 1);
      Board.Segments[0].SegmentId := GenerateMmpId('sg');
      Board.Segments[0].OrderIdx := 1;
      Board.Segments[0].DurationSec := Board.DurationSec;
      Board.Segments[0].DialogueText := Board.DialogueText;
      Board.Segments[0].NotesText := Board.DirectionNotes;
    end;
    LastSegment := High(Board.Segments);
    Board.Segments[0].OpeningAssetId := FrameId;
    Board.Segments[0].OpeningUri := RelUri;
    Board.Segments[LastSegment].ClosingAssetId := FrameId;
    Board.Segments[LastSegment].ClosingUri := RelUri;

    if IsNew then
      SetLength(FBoards, Index + 1)
    else
      PreviousBoard := FBoards[Index];
    FBoards[Index] := Board;
    try
      Saved := SaveBoardsDraft;
      if not Saved then raise Exception.Create('Nao foi possivel salvar o rascunho.');
    finally
      if not Saved then
      begin
        if IsNew then SetLength(FBoards, Index)
        else FBoards[Index] := PreviousBoard;
      end;
    end;
  finally
    if SheetFile <> '' then DeleteFile(SheetFile);
    if not Saved then DeleteFile(OutputFile);
  end;
end;

procedure TMboardMainForm.OnGenerateFromSourcesClick(Sender: TObject);
var
  Err, FirstError: string;
  Scenes: TScriptScenes;
  VisualRev: TMmpRevisionInfo;
  VisualIndex: TJSONObject;
  Entities: TJSONArray;
  I, Generated: Integer;
  PreviousCursor: TCursor;
begin
  if not FProd.Loaded then Exit;
  if not ReadScriptScenes(Scenes, Err) then
  begin
    Notify(Err, mtWarning);
    Exit;
  end;
  if Length(Scenes) = 0 then
  begin
    Notify('O roteiro nao contem cenas para gerar.', mtInformation);
    Exit;
  end;

  VisualIndex := nil;
  Entities := nil;
  Generated := 0;
  FirstError := '';
  PreviousCursor := Screen.Cursor;
  Screen.Cursor := crHourGlass;
  try
    try
      if FindRevisionInProject(FVisualProj, FVisualRevId, VisualRev) then
      begin
        VisualIndex := ReadVisualEntities(VisualRev);
        if VisualIndex <> nil then Entities := TJSONArray(VisualIndex.Find('entities'));
      end;
      FScriptScenes := Scenes;
      for I := 0 to High(Scenes) do
      begin
        FStatusLabel.Caption := Format('Gerando imagem %d de %d: %s',
          [I + 1, Length(Scenes), Scenes[I].Heading]);
        FStatusLabel.Repaint;
        try
          GenerateSceneImage(Scenes[I], VisualRev, Entities);
          Inc(Generated);
        except
          on E: Exception do
          begin
            Err := Scenes[I].Heading + ': ' + E.Message;
            if FirstError = '' then FirstError := Err;
            LogMsg('Falha ao gerar imagem de ' + Err);
          end;
        end;
      end;
    except
      on E: Exception do FirstError := E.Message;
    end;
  finally
    VisualIndex.Free;
    Screen.Cursor := PreviousCursor;
  end;

  RefreshBoardsGrid;
  Err := Format('Imagens geradas para %d de %d cenas.', [Generated, Length(Scenes)]);
  LogMsg(Err);
  if FirstError <> '' then Notify(Err + LineEnding + FirstError, mtWarning);
end;

procedure TMboardMainForm.OnSubdivideClick(Sender: TObject);
var
  CountStr, BaseRevDir, MidId, MidRel: string;
  N, I, SegDur, Rem: Integer;
begin
  if (FSelectedBoard < 0) or (FSelectedBoard > High(FBoards)) then Exit;
  CountStr := '2';
  if not InputQuery('Subdividir Cena em Segmentos', 'Quantidade de segmentos:', CountStr) then Exit;
  N := StrToIntDef(CountStr, 2);
  if N < 1 then N := 1;
  if N > 60 then N := 60;

  BaseRevDir := MmpDraftDir(FProjectDir);
  SegDur := FBoards[FSelectedBoard].DurationSec div N;
  Rem := FBoards[FSelectedBoard].DurationSec mod N;
  SetLength(FBoards[FSelectedBoard].Segments, N);

  for I := 0 to N - 1 do
  begin
    FBoards[FSelectedBoard].Segments[I].SegmentId := GenerateMmpId('sg');
    FBoards[FSelectedBoard].Segments[I].OrderIdx := I + 1;
    FBoards[FSelectedBoard].Segments[I].DurationSec := SegDur;
    if I = N - 1 then
      FBoards[FSelectedBoard].Segments[I].DurationSec := SegDur + Rem;

    if I = 0 then
    begin
      FBoards[FSelectedBoard].Segments[I].OpeningAssetId := FBoards[FSelectedBoard].OpeningAssetId;
      FBoards[FSelectedBoard].Segments[I].OpeningUri := FBoards[FSelectedBoard].OpeningUri;
    end
    else
    begin
      // Continuidade exata: o asset inicial do segmento i eh exatamente o final do segmento i-1
      FBoards[FSelectedBoard].Segments[I].OpeningAssetId := FBoards[FSelectedBoard].Segments[I - 1].ClosingAssetId;
      FBoards[FSelectedBoard].Segments[I].OpeningUri := FBoards[FSelectedBoard].Segments[I - 1].ClosingUri;
    end;

    if I = N - 1 then
    begin
      FBoards[FSelectedBoard].Segments[I].ClosingAssetId := FBoards[FSelectedBoard].ClosingAssetId;
      FBoards[FSelectedBoard].Segments[I].ClosingUri := FBoards[FSelectedBoard].ClosingUri;
    end
    else
    begin
      MidId := GenerateMmpId('a_qmid');
      MidRel := 'images/quadros/' + FBoards[FSelectedBoard].SceneId + '_mid_' + IntToStr(I + 1) + '.bmp';
      SavePlaceholderBitmap(BaseRevDir + PathDelim + StringReplace(MidRel, '/', PathDelim, [rfReplaceAll]),
        FBoards[FSelectedBoard].Heading + ' [TRANSICAO ' + IntToStr(I + 1) + ']',
        'Quadro de fronteira compartilhado', 'Asset: ' + MidId, $003A3A28);
      FBoards[FSelectedBoard].Segments[I].ClosingAssetId := MidId;
      FBoards[FSelectedBoard].Segments[I].ClosingUri := MidRel;
    end;
    FBoards[FSelectedBoard].Segments[I].NotesText := 'Segmento ' + IntToStr(I + 1) + '/' + IntToStr(N);
  end;

  RefreshBoardsGrid;
  RefreshSegmentsGrid;
  LogMsg('Cena subdividida em ' + IntToStr(N) + ' segmentos com continuidade exata por asset_id.');
end;

procedure TMboardMainForm.RefreshBoardsGrid(KeepSelection: Boolean);
var
  UsedBoards: array of Boolean;
  I, J, Row, BoardIndex, SelectedRow, RowCount: Integer;
  PreviousSceneId, PreviousBoardId, SceneId, Heading, Duration, Segments, Status,
    BoardId: string;
begin
  PreviousSceneId := '';
  PreviousBoardId := '';
  if KeepSelection and (FBoardsGrid.Row > 0) then
  begin
    PreviousSceneId := FBoardsGrid.Cells[0, FBoardsGrid.Row];
    PreviousBoardId := FBoardsGrid.Cells[5, FBoardsGrid.Row];
  end;

  { Primeiro as cenas do roteiro, mesmo sem storyboard. Quadros de outras
    revisoes do roteiro continuam acessiveis ao abrir um storyboard existente. }
  SetLength(UsedBoards, Length(FBoards));
  SetLength(FBoardIndexByRow, Length(FScriptScenes) + Length(FBoards));
  for I := 0 to High(FScriptScenes) do
  begin
    FBoardIndexByRow[I] := -1;
    for J := 0 to High(FBoards) do
      if (not UsedBoards[J]) and SameText(FScriptScenes[I].SceneId, FBoards[J].SceneId) then
      begin
        FBoardIndexByRow[I] := J;
        UsedBoards[J] := True;
        Break;
      end;
  end;
  RowCount := Length(FScriptScenes);
  for J := 0 to High(FBoards) do
    if not UsedBoards[J] then
    begin
      FBoardIndexByRow[RowCount] := J;
      Inc(RowCount);
    end;
  SetLength(FBoardIndexByRow, RowCount);

  FBoardsGrid.OnSelection := nil;
  FBoardsGrid.BeginUpdate;
  try
    if RowCount = 0 then
    begin
      FBoardsGrid.RowCount := 2;
      for I := 0 to FBoardsGrid.ColCount - 1 do FBoardsGrid.Cells[I, 1] := '';
    end
    else
      FBoardsGrid.RowCount := RowCount + 1;
    SelectedRow := 0;
    for I := 0 to High(FBoardIndexByRow) do
    begin
      Row := I + 1;
      BoardIndex := FBoardIndexByRow[I];
      if BoardIndex >= 0 then
      begin
        SceneId := FBoards[BoardIndex].SceneId;
        Heading := FBoards[BoardIndex].Heading;
        Duration := IntToStr(FBoards[BoardIndex].DurationSec);
        Segments := IntToStr(Length(FBoards[BoardIndex].Segments));
        Status := FBoards[BoardIndex].Status;
        BoardId := FBoards[BoardIndex].BoardId;
      end
      else
      begin
        SceneId := FScriptScenes[I].SceneId;
        Heading := FScriptScenes[I].Heading;
        Duration := IntToStr(FScriptScenes[I].DurationSec);
        Segments := '';
        Status := 'A gerar';
        BoardId := '';
      end;
      FBoardsGrid.Cells[0, Row] := SceneId;
      FBoardsGrid.Cells[1, Row] := Heading;
      FBoardsGrid.Cells[2, Row] := Duration;
      FBoardsGrid.Cells[3, Row] := Segments;
      FBoardsGrid.Cells[4, Row] := Status;
      FBoardsGrid.Cells[5, Row] := BoardId;
      if ((PreviousBoardId <> '') and SameText(BoardId, PreviousBoardId)) or
         ((PreviousSceneId <> '') and SameText(SceneId, PreviousSceneId) and
          (SelectedRow = 0)) then
        SelectedRow := Row;
    end;
    if SelectedRow = 0 then SelectedRow := 1;
    FBoardsGrid.Row := SelectedRow;
  finally
    FBoardsGrid.EndUpdate;
    FBoardsGrid.OnSelection := @OnBoardsGridSelection;
  end;
  RefreshSelectedBoard(FBoardsGrid.Row);
end;

procedure TMboardMainForm.RefreshSelectedBoard(SceneRow: Integer);
var
  SceneIndex: Integer;
  HasBoard, SharedFrame: Boolean;

  procedure LoadFrame(Image: TImage; FrameLabel: TLabel; const RelUri: string);
  var
    Path: string;
  begin
    Path := MmpResolveDraftOrRevisionFile(FProjectDir, FCurrentRevId, RelUri);
    if Path <> '' then
    begin
      try
        Image.Picture.LoadFromFile(Path);
        Exit;
      except
        on E: Exception do
        begin
          Image.Picture.Clear;
          LogMsg('Nao foi possivel exibir o quadro: ' + E.Message);
        end;
      end;
    end;
    FrameLabel.Caption := FrameLabel.Caption + ' (indisponivel)';
  end;

begin
  SceneIndex := SceneRow - 1;
  FSelectedBoard := -1;
  if (SceneIndex >= 0) and (SceneIndex <= High(FBoardIndexByRow)) then
    FSelectedBoard := FBoardIndexByRow[SceneIndex];
  HasBoard := FSelectedBoard >= 0;

  FBtnSubdiv.Enabled := HasBoard;
  FBtnApprove.Enabled := HasBoard;
  FBtnApply.Enabled := HasBoard;
  FDurEdit.ReadOnly := not HasBoard;
  FDialogueMemo.ReadOnly := not HasBoard;
  FNotesMemo.ReadOnly := not HasBoard;
  FOpenImg.Picture.Clear;
  FCloseImg.Picture.Clear;
  FOpenImg.Width := 280;
  FOpenFrameLabel.Caption := 'Quadro inicial';
  FCloseFrameLabel.Caption := 'Quadro final';

  if HasBoard then
  begin
    FDurEdit.Text := IntToStr(FBoards[FSelectedBoard].DurationSec);
    FDialogueMemo.Text := FBoards[FSelectedBoard].DialogueText;
    FNotesMemo.Text := FBoards[FSelectedBoard].DirectionNotes;
    SharedFrame := (FBoards[FSelectedBoard].OpeningUri <> '') and
      SameText(FBoards[FSelectedBoard].OpeningUri, FBoards[FSelectedBoard].ClosingUri);
    if SharedFrame then
    begin
      FOpenFrameLabel.Caption := 'Imagem da cena';
      FCloseFrameLabel.Caption := '';
      FOpenImg.Width := 576;
    end;
    LoadFrame(FOpenImg, FOpenFrameLabel, FBoards[FSelectedBoard].OpeningUri);
    if not SharedFrame then
      LoadFrame(FCloseImg, FCloseFrameLabel, FBoards[FSelectedBoard].ClosingUri);
  end
  else if (SceneIndex >= 0) and (SceneIndex <= High(FScriptScenes)) then
  begin
    FDurEdit.Text := IntToStr(FScriptScenes[SceneIndex].DurationSec);
    FDialogueMemo.Text := FScriptScenes[SceneIndex].DialogueText;
    FNotesMemo.Text := FScriptScenes[SceneIndex].DirectionNotes;
    FOpenFrameLabel.Caption := 'Imagem da cena (a gerar)';
    FCloseFrameLabel.Caption := '';
  end
  else
  begin
    FDurEdit.Clear;
    FDialogueMemo.Clear;
    FNotesMemo.Clear;
  end;
  RefreshSegmentsGrid;
end;

procedure TMboardMainForm.RefreshSegmentsGrid;
var
  I, Row: Integer;
begin
  if (FSelectedBoard < 0) or (FSelectedBoard > High(FBoards)) or
     (Length(FBoards[FSelectedBoard].Segments) = 0) then
  begin
    FSegmentsGrid.RowCount := 2;
    for I := 0 to FSegmentsGrid.ColCount - 1 do FSegmentsGrid.Cells[I, 1] := '';
    Exit;
  end;
  FSegmentsGrid.RowCount := Length(FBoards[FSelectedBoard].Segments) + 1;
  for I := 0 to High(FBoards[FSelectedBoard].Segments) do
  begin
    Row := I + 1;
    with FBoards[FSelectedBoard].Segments[I] do
    begin
      FSegmentsGrid.Cells[0, Row] := SegmentId;
      FSegmentsGrid.Cells[1, Row] := IntToStr(OrderIdx);
      FSegmentsGrid.Cells[2, Row] := IntToStr(DurationSec);
      FSegmentsGrid.Cells[3, Row] := OpeningAssetId;
      FSegmentsGrid.Cells[4, Row] := ClosingAssetId;
      FSegmentsGrid.Cells[5, Row] := NotesText;
    end;
  end;
end;

function TMboardMainForm.BoardsToJson: string;
var
  Root, BObj, SObj: TJSONObject;
  BArr, SArr: TJSONArray;
  I, J: Integer;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('schema', 'mmp.mboard.storyboard/1');
    Root.Add('script_revision', FScriptRevId);
    Root.Add('visual_revision', FVisualRevId);
    BArr := TJSONArray.Create;
    for I := 0 to High(FBoards) do
    begin
      BObj := TJSONObject.Create;
      BObj.Add('board_id', FBoards[I].BoardId);
      BObj.Add('scene_id', FBoards[I].SceneId);
      BObj.Add('order', FBoards[I].OrderIdx);
      BObj.Add('heading', FBoards[I].Heading);
      BObj.Add('estimated_duration_seconds', FBoards[I].DurationSec);
      BObj.Add('opening_asset_id', FBoards[I].OpeningAssetId);
      BObj.Add('opening_uri', FBoards[I].OpeningUri);
      BObj.Add('closing_asset_id', FBoards[I].ClosingAssetId);
      BObj.Add('closing_uri', FBoards[I].ClosingUri);
      BObj.Add('dialogue', FBoards[I].DialogueText);
      BObj.Add('direction_notes', FBoards[I].DirectionNotes);
      BObj.Add('status', FBoards[I].Status);
      SArr := TJSONArray.Create;
      for J := 0 to High(FBoards[I].Segments) do
      begin
        SObj := TJSONObject.Create;
        SObj.Add('segment_id', FBoards[I].Segments[J].SegmentId);
        SObj.Add('order', FBoards[I].Segments[J].OrderIdx);
        SObj.Add('duration_seconds', FBoards[I].Segments[J].DurationSec);
        SObj.Add('opening_asset_id', FBoards[I].Segments[J].OpeningAssetId);
        SObj.Add('opening_uri', FBoards[I].Segments[J].OpeningUri);
        SObj.Add('closing_asset_id', FBoards[I].Segments[J].ClosingAssetId);
        SObj.Add('closing_uri', FBoards[I].Segments[J].ClosingUri);
        SObj.Add('dialogue', FBoards[I].Segments[J].DialogueText);
        SObj.Add('direction_notes', FBoards[I].Segments[J].NotesText);
        SArr.Add(SObj);
      end;
      BObj.Add('segments', SArr);
      BArr.Add(BObj);
    end;
    Root.Add('scene_boards', BArr);
    Result := Root.FormatJSON;
  finally
    Root.Free;
  end;
end;

procedure TMboardMainForm.SaveRevision(const NewState, ChangeEventId: string);
var
  PrepRev, RevDir, OldRevDir, NewRev, ErrMsg: string;
  Srcs: array of TMmpSourceRef;
  Arts: array of TMmpArtifactInput;
  RevInfo: TMmpRevisionInfo;
  I, J, ArtCount: Integer;

  procedure CopyAndAddFrame(const Aid, SceneId, SegId, RelUri, StatusStr: string);
  var
    SrcF, DstF: string;
    FS1, FS2: TFileStream;
  begin
    if RelUri = '' then Exit;
    SrcF := MmpResolveDraftOrRevisionFile(FProjectDir, FCurrentRevId, RelUri);
    DstF := RevDir + PathDelim + StringReplace(RelUri, '/', PathDelim, [rfReplaceAll]);
    if FileExists(SrcF) and not SameText(SrcF, DstF) then
    begin
      ForceDirectories(ExtractFileDir(DstF));
      FS1 := TFileStream.Create(SrcF, fmOpenRead or fmShareDenyNone);
      try
        FS2 := TFileStream.Create(DstF, fmCreate);
        try
          FS2.CopyFrom(FS1, 0);
        finally
          FS2.Free;
        end;
      finally
        FS1.Free;
      end;
    end;
    ArtCount := Length(Arts);
    SetLength(Arts, ArtCount + 1);
    Arts[ArtCount].ArtifactId := Aid;
    Arts[ArtCount].Kind := 'storyboard.frame';
    Arts[ArtCount].SceneId := SceneId;
    Arts[ArtCount].SegmentId := SegId;
    Arts[ArtCount].RelUri := RelUri;
    if SameText(ExtractFileExt(RelUri), '.png') then
      Arts[ArtCount].MimeType := 'image/png'
    else
      Arts[ArtCount].MimeType := 'image/bmp';
    Arts[ArtCount].Status := StatusStr;
  end;
begin
  if not FProd.Loaded then Exit;
  if not PrepareNextRevisionDir(FProj.ProjectFilePath, PrepRev, RevDir) then Exit;
  OldRevDir := IncludeTrailingPathDelimiter(FProjectDir) + 'revisions' + PathDelim + FCurrentRevId;

  if not AtomicWriteTextFile(RevDir + PathDelim + 'storyboard' + PathDelim + 'scenes.json',
    BoardsToJson, False) then
  begin
    MmpDiscardUnpublishedRevisionDir(RevDir);
    Notify('Falha ao gravar storyboard/scenes.json.', mtError);
    Exit;
  end;

  SetLength(Arts, 1);
  Arts[0].ArtifactId := GenerateMmpId('a');
  Arts[0].Kind := 'storyboard.segment';
  Arts[0].RelUri := 'storyboard/scenes.json';
  Arts[0].MimeType := 'application/json';
  Arts[0].Status := NewState;

  for I := 0 to High(FBoards) do
  begin
    CopyAndAddFrame(FBoards[I].OpeningAssetId, FBoards[I].SceneId, '', FBoards[I].OpeningUri, FBoards[I].Status);
    if (FBoards[I].ClosingAssetId <> FBoards[I].OpeningAssetId) or
       (FBoards[I].ClosingUri <> FBoards[I].OpeningUri) then
      CopyAndAddFrame(FBoards[I].ClosingAssetId, FBoards[I].SceneId, '', FBoards[I].ClosingUri, FBoards[I].Status);
    for J := 0 to High(FBoards[I].Segments) do
      if (J < High(FBoards[I].Segments)) then
        CopyAndAddFrame(FBoards[I].Segments[J].ClosingAssetId, FBoards[I].SceneId,
          FBoards[I].Segments[J].SegmentId, FBoards[I].Segments[J].ClosingUri, FBoards[I].Status);
  end;

  SetLength(Srcs, 2);
  Srcs[0].ResolvedApp := 'MScript';
  Srcs[1].ResolvedApp := 'MVisual';
  Srcs[0].ProjectId := FScriptProj.ProjectId;
  Srcs[0].RevisionId := FScriptRevId;
  if FindRevisionInProject(FScriptProj, FScriptRevId, RevInfo) then
    Srcs[0].ManifestSha256 := RevInfo.ManifestSha256;

  Srcs[1].ProjectId := FVisualProj.ProjectId;
  Srcs[1].RevisionId := FVisualRevId;
  if FindRevisionInProject(FVisualProj, FVisualRevId, RevInfo) then
    Srcs[1].ManifestSha256 := RevInfo.ManifestSha256;

  if PublishProjectRevision(FProd.ProductionId, FProj.ProjectFilePath, 'MBoard',
    FCurrentRevId, NewState, ChangeEventId, Srcs, Arts, NewRev, ErrMsg, PrepRev) then
  begin
    MmpClearDraftDir(FProjectDir);
    LogMsg('Revisao MBoard publicada: ' + NewRev + ' [' + NewState + ']');
    LoadProductionAndRevision(FProd.RootDir, FProj.ProjectId, NewRev);
  end
  else
  begin
    MmpDiscardUnpublishedRevisionDir(RevDir);
    Notify(ErrMsg, mtError);
  end;
end;

function TMboardMainForm.AllBoardsApproved: Boolean;
var
  I: Integer;
begin
  Result := Length(FBoards) > 0;
  for I := 0 to High(FBoards) do
    if not SameText(FBoards[I].Status, 'approved') then
      Exit(False);
end;

{ Remove as notas de enquadramento acrescentadas pela IA ("[IA] ...") para que
  nao sejam propagadas como acao do roteiro. }
function StripAiNotes(const S: string): string;
var
  L: TStringList;
  I: Integer;
begin
  L := TStringList.Create;
  try
    L.Text := S;
    for I := L.Count - 1 downto 0 do
      if Copy(TrimLeft(L[I]), 1, 4) = '[IA]' then
        L.Delete(I);
    Result := TrimRight(L.Text);
  finally
    L.Free;
  end;
end;

{ Monta as operacoes script.patch (docs/specs/02-mscript 8.4) comparando os
  storyboards editados com as cenas do roteiro de origem. }
function TMboardMainForm.BuildCascadeOperations(out OpsJson, AffectedCsv: string): Integer;
var
  ScriptPath, Content, OldAction, OldDialogue, NewAction, NewDialogue: string;
  Data: TJSONData;
  Obj, SItem, Op: TJSONObject;
  Scenes, Ops: TJSONArray;
  I, J: Integer;
begin
  Result := 0;
  OpsJson := '';
  AffectedCsv := '';
  ScriptPath := ScriptFilePath;
  if (ScriptPath = '') or (not ReadTextFileUtf8(ScriptPath, Content)) then Exit;
  try
    Data := GetJSON(Content);
  except
    Exit;
  end;
  if not (Data is TJSONObject) then begin Data.Free; Exit; end;
  Obj := TJSONObject(Data);
  Ops := TJSONArray.Create;
  try
    if not (Obj.Find('scenes') is TJSONArray) then Exit;
    Scenes := TJSONArray(Obj.Find('scenes'));
    for I := 0 to High(FBoards) do
    begin
      if not SameText(FBoards[I].Status, 'edited') then Continue;
      for J := 0 to Scenes.Count - 1 do
      begin
        if not (Scenes.Items[J] is TJSONObject) then Continue;
        SItem := TJSONObject(Scenes.Items[J]);
        if not SameText(SItem.Get('scene_id', ''), FBoards[I].SceneId) then Continue;
        OldAction := SItem.Get('action', '');
        OldDialogue := SItem.Get('dialogue_text', '');
        NewAction := StripAiNotes(FBoards[I].DirectionNotes);
        NewDialogue := FBoards[I].DialogueText;
        if (Trim(OldAction) <> '') and (Trim(NewAction) <> Trim(OldAction)) then
        begin
          Op := TJSONObject.Create;
          Op.Add('op', 'replace_text');
          Op.Add('scene_id', FBoards[I].SceneId);
          Op.Add('field', 'action');
          Op.Add('from', OldAction);
          Op.Add('to', NewAction);
          Ops.Add(Op);
          Inc(Result);
        end;
        if (Trim(OldDialogue) <> '') and (Trim(NewDialogue) <> Trim(OldDialogue)) then
        begin
          Op := TJSONObject.Create;
          Op.Add('op', 'replace_text');
          Op.Add('scene_id', FBoards[I].SceneId);
          Op.Add('field', 'dialogue');
          Op.Add('from', OldDialogue);
          Op.Add('to', NewDialogue);
          Ops.Add(Op);
          Inc(Result);
        end;
        if (SItem.Get('estimated_duration', 0) > 0) and
           (SItem.Get('estimated_duration', 0) <> FBoards[I].DurationSec) then
        begin
          Op := TJSONObject.Create;
          Op.Add('op', 'set_duration');
          Op.Add('scene_id', FBoards[I].SceneId);
          Op.Add('estimated_duration_ms', Int64(FBoards[I].DurationSec) * 1000);
          Ops.Add(Op);
          Inc(Result);
        end;
        if Result > 0 then
        begin
          if Pos(FBoards[I].SceneId, AffectedCsv) = 0 then
          begin
            if AffectedCsv <> '' then AffectedCsv := AffectedCsv + ',';
            AffectedCsv := AffectedCsv + FBoards[I].SceneId;
          end;
        end;
        Break;
      end;
    end;
    if Result > 0 then
      OpsJson := Ops.AsJSON;
  finally
    Ops.Free;
    Obj.Free;
  end;
end;

procedure TMboardMainForm.OnAiConfigClick(Sender: TObject);
begin
  if FAi.ShowConfigDialog(Self) then
    LogMsg('IA configurada: ' + FAi.ProviderDisplayName);
end;

procedure TMboardMainForm.OnApplyEditClick(Sender: TObject);
begin
  if (FSelectedBoard < 0) or (FSelectedBoard > High(FBoards)) then Exit;
  FBoards[FSelectedBoard].DurationSec := StrToIntDef(FDurEdit.Text, 30);
  FBoards[FSelectedBoard].DialogueText := FDialogueMemo.Text;
  FBoards[FSelectedBoard].DirectionNotes := FNotesMemo.Text;
  FBoards[FSelectedBoard].Status := 'edited';
  SaveBoardsDraft;
  RefreshBoardsGrid;
  LogMsg('Ajuste em rascunho aplicado no storyboard (MScript/MVisual ainda inalterados).');
end;

procedure TMboardMainForm.OnApproveBoardClick(Sender: TObject);
begin
  if (FSelectedBoard < 0) or (FSelectedBoard > High(FBoards)) then Exit;
  FBoards[FSelectedBoard].Status := 'approved';
  SaveBoardsDraft;
  RefreshBoardsGrid;
end;

procedure TMboardMainForm.OnPublishClick(Sender: TObject);
begin
  if not FProd.Loaded then Exit;
  { "approved" so com todos os storyboards aprovados por pessoa }
  if AllBoardsApproved then
    SaveRevision('approved', '')
  else
    SaveRevision('published', '');
end;

procedure TMboardMainForm.OnEmitCascadeClick(Sender: TObject);
var
  EvtId, TxId, Desc, OpsJson, AffectedCsv, Summary: string;
  OpCount: Integer;
  Ok: Boolean;
begin
  if not FProd.Loaded then Exit;
  OpCount := BuildCascadeOperations(OpsJson, AffectedCsv);
  if OpCount = 0 then
  begin
    MessageDlg('Nenhum ajuste editorial a propagar.' + LineEnding +
      'Selecione um storyboard, edite falas, acao ou duracao e clique em "Salvar Ajuste (Rascunho)" antes de sincronizar.',
      mtInformation, [mbOK], 0);
    Exit;
  end;

  Desc := 'Ajuste editorial aprovado no MBoard';
  if not InputQuery('Sincronizacao em Cascata',
    IntToStr(OpCount) + ' alteracao(oes) em ' + AffectedCsv + '.' + LineEnding +
    'Descreva a alteracao para MScript -> MVisual -> MBoard:', Desc) then
    Exit;

  { os ajustes ficam no rascunho: se a cascata parar, "Retomar" no MMenu
    continua de onde parou sem perder as edicoes }
  SaveBoardsDraft;

  { Evento script.patch com operacoes estruturadas; fonte = revisao do roteiro. }
  if not EmitSyncEventEx(FProd.RootDir, 'MBoard', 'MScript', FScriptProj.ProjectId,
    FScriptRevId, Desc, 'MScript', 'queued', '', EvtId, TxId, OpsJson, AffectedCsv,
    FProj.ProjectId, FCurrentRevId, FAi.Settings.UserName, 'MVisual,MBoard') then
  begin
    MessageDlg('Nao foi possivel registrar o evento de sincronizacao.', mtError, [mbOK], 0);
    Exit;
  end;
  LogMsg('Evento de cascata ' + EvtId + ' (transacao ' + TxId + ') registrado para MScript.');

  Screen.Cursor := crHourGlass;
  try
    Ok := ContinueCascade(TxId, Summary);
  finally
    Screen.Cursor := crDefault;
  end;
  if Ok then
    MessageDlg('Sincronizacao ' + TxId + ' concluida:' + LineEnding + Summary, mtInformation, [mbOK], 0)
  else
    MessageDlg('A sincronizacao ' + TxId + ' parou:' + LineEnding + Summary + LineEnding +
      'Corrija a causa e use "Retomar transacao" em Sincronizacoes no MMenu.', mtWarning, [mbOK], 0);
end;

procedure TMboardMainForm.Notify(const Msg: string; Kind: TMsgDlgType);
begin
  if GMBoardHeadless then
  begin
    if Kind in [mtError, mtWarning] then FHeadlessError := Msg;
    WriteCliLine(Msg);
  end
  else
    MessageDlg(Msg, Kind, [mbOK], 0);
end;

function TMboardMainForm.SaveBoardsDraft: Boolean;
begin
  Result := FProd.Loaded and
    AtomicWriteTextFile(MmpDraftFilePath(FProjectDir, 'storyboard/scenes.json'), BoardsToJson);
end;

{ Relê a producao para enxergar revisoes publicadas por outros programas
  (sem recarregar os storyboards em memoria). }
procedure TMboardMainForm.RefreshSourceProjects;
var
  P: TMmpProduction;
  Own: TMmpProjectRef;
begin
  if not LoadProduction(FProd.RootDir, False, P) then Exit;
  FProd := P;
  FindProjectByApp(FProd, 1, FScriptProj);
  FindProjectByApp(FProd, 2, FVisualProj);
  if FindProjectByApp(FProd, 3, Own) then FProj := Own;
end;

function StageExitText(Code: Integer; const App, RunErr: string): string;
begin
  if Code < 0 then Result := RunErr
  else if Code = EXIT_LOCKED then
    Result := App + ' esta aberto (instancia unica); feche-o e use Retomar no MMenu.'
  else if Code = EXIT_EVENT_AMBIGUOUS then
    Result := 'Alteracao ambigua, fonte desatualizada ou rascunho aberto em ' + App +
      '; exige decisao humana (codigo 7).'
  else
    Result := App + ' terminou com codigo ' + IntToStr(Code) + '.';
end;

function TMboardMainForm.ContinueCascade(const TxId: string; out Summary: string): Boolean;
var
  TxPath, Content, RootEvt, App, StStatus, EvtId, EvtFile, Archived, RunErr, NewRev,
    AffCsv, Desc: string;
  Data: TJSONData;
  TxObj, St: TJSONObject;
  Stages, Aff: TJSONArray;
  I, J, Code: Integer;
  Lines: TStringList;
  Already: Boolean;

  procedure StageFail(const Msg: string);
  begin
    MmpUpdateTransactionStage(FProd.RootDir, TxId, App, 'failed', '', Msg);
    Lines.Add('- ' + App + ': FALHOU - ' + Msg);
    LogMsg('FALHA na sincronizacao ' + TxId + ' (' + App + '): ' + Msg);
  end;

  procedure StageOk(const Rev, Note: string);
  begin
    MmpUpdateTransactionStage(FProd.RootDir, TxId, App, 'complete', Rev, '');
    Lines.Add('- ' + App + ': revisao ' + Rev + Note);
    LogMsg('Sincronizacao ' + TxId + ': ' + App + ' -> ' + Rev + Note);
  end;

begin
  Result := False;
  Summary := '';
  if not FProd.Loaded then Exit;
  TxPath := IncludeTrailingPathDelimiter(FProd.RootDir) + 'shared' + PathDelim + 'transactions' +
    PathDelim + TxId + '.json';
  if not ReadTextFileUtf8(TxPath, Content) then
  begin
    Summary := 'Transacao ' + TxId + ' nao encontrada.';
    Exit;
  end;
  Data := GetJSON(Content);
  Lines := TStringList.Create;
  try
    if not (Data is TJSONObject) or not (TJSONObject(Data).Find('stages') is TJSONArray) then
    begin
      Summary := 'Transacao ' + TxId + ' invalida.';
      Exit;
    end;
    TxObj := TJSONObject(Data);
    RootEvt := TxObj.Get('root_event_id', '');
    Stages := TJSONArray(TxObj.Find('stages'));
    AffCsv := '';
    Desc := 'Atualizacao de fontes da cascata ' + TxId;

    for I := 0 to Stages.Count - 1 do
    begin
      if not (Stages.Items[I] is TJSONObject) then Continue;
      St := TJSONObject(Stages.Items[I]);
      App := St.Get('application', '');
      StStatus := St.Get('status', '');
      EvtId := St.Get('event_id', '');
      if SameText(StStatus, 'complete') then
      begin
        Lines.Add('- ' + App + ': ja concluido (' + St.Get('revision_after', '') + ')');
        Continue;
      end;

      if SameText(App, 'MScript') then
      begin
        { afetados e resumo vem do evento raiz }
        EvtFile := IncludeTrailingPathDelimiter(FProd.RootDir) + 'shared' + PathDelim + 'events' +
          PathDelim + 'inbox' + PathDelim + 'MScript' + PathDelim + EvtId + '.json';
        Archived := IncludeTrailingPathDelimiter(FProd.RootDir) + 'shared' + PathDelim + 'events' +
          PathDelim + 'archive' + PathDelim + EvtId + '.json';
        if not FileExists(EvtFile) and FileExists(Archived) then EvtFile := Archived;
        if FileExists(EvtFile) and ReadTextFileUtf8(EvtFile, Content) then
        begin
          FreeAndNil(Data);
          Data := GetJSON(Content);
          if Data is TJSONObject then
          begin
            if TJSONObject(Data).FindPath('requested_change.summary') <> nil then
              Desc := TJSONObject(Data).FindPath('requested_change.summary').AsString;
            if TJSONObject(Data).Find('affected_ids') is TJSONArray then
            begin
              Aff := TJSONArray(TJSONObject(Data).Find('affected_ids'));
              for J := 0 to Aff.Count - 1 do
              begin
                if AffCsv <> '' then AffCsv := AffCsv + ',';
                AffCsv := AffCsv + Aff.Strings[J];
              end;
            end;
          end;
          { Data agora e o evento; a transacao e relida abaixo }
          FreeAndNil(Data);
          ReadTextFileUtf8(TxPath, Content);
          Data := GetJSON(Content);
          TxObj := TJSONObject(Data);
          Stages := TJSONArray(TxObj.Find('stages'));
        end;
        if SameText(EvtFile, Archived) then
        begin
          RefreshSourceProjects;
          StageOk(FScriptProj.ActiveRevision, ' (evento ja aplicado)');
          Continue;
        end;
        if not FileExists(EvtFile) then
        begin
          StageFail('evento ' + EvtId + ' nao encontrado na caixa do MScript');
          Exit;
        end;
        Code := MmpRunHeadlessEvent(maMScript, FProd.RootDir, FScriptProj.ProjectId, EvtFile, RunErr);
        if Code <> EXIT_OK then
        begin
          StageFail(StageExitText(Code, 'MScript', RunErr));
          Exit;
        end;
        RefreshSourceProjects;
        StageOk(FScriptProj.ActiveRevision, '');
      end

      else if SameText(App, 'MVisual') then
      begin
        RefreshSourceProjects;
        Already := False;
        for J := 0 to High(FVisualProj.Revisions) do
          if (EvtId <> '') and SameText(FVisualProj.Revisions[J].ChangeEventId, EvtId) then
            Already := True;
        if Already then
        begin
          StageOk(FVisualProj.ActiveRevision, ' (evento ja aplicado)');
          Continue;
        end;
        EvtFile := '';
        if EvtId <> '' then
        begin
          EvtFile := IncludeTrailingPathDelimiter(FProd.RootDir) + 'shared' + PathDelim + 'events' +
            PathDelim + 'inbox' + PathDelim + 'MVisual' + PathDelim + EvtId + '.json';
          if not FileExists(EvtFile) then EvtFile := '';
        end;
        if EvtFile = '' then
          if not MmpEmitStageEvent(FProd.RootDir, TxId, RootEvt, 'MBoard', 'MVisual',
            FVisualProj.ProjectId, FVisualProj.ActiveRevision,
            Desc + ' (roteiro ' + FScriptProj.ActiveRevision + ')', AffCsv, EvtId, EvtFile) then
          begin
            StageFail('nao foi possivel registrar o evento para o MVisual');
            Exit;
          end;
        Code := MmpRunHeadlessEvent(maMVisual, FProd.RootDir, FVisualProj.ProjectId, EvtFile, RunErr);
        if Code <> EXIT_OK then
        begin
          if RunErr = '' then RunErr := MmpJsonFileGet(EvtFile, 'error');
          if (Code = EXIT_EVENT_AMBIGUOUS) and (MmpJsonFileGet(EvtFile, 'error') <> '') then
            StageFail(MmpJsonFileGet(EvtFile, 'error'))
          else
            StageFail(StageExitText(Code, 'MVisual', RunErr));
          Exit;
        end;
        RefreshSourceProjects;
        StageOk(FVisualProj.ActiveRevision, '');
      end

      else if SameText(App, 'MBoard') then
      begin
        RefreshSourceProjects;
        Already := False;
        for J := 0 to High(FProj.Revisions) do
          if SameText(FProj.Revisions[J].ChangeEventId, RootEvt) then
          begin
            Already := True;
            NewRev := FProj.Revisions[J].RevisionId;
          end;
        if not Already then
        begin
          { estagio proprio: o storyboard passa a apontar para as novas
            revisoes do roteiro e da biblioteca visual }
          FScriptRevId := FScriptProj.ActiveRevision;
          FVisualRevId := FVisualProj.ActiveRevision;
          FHeadlessError := '';
          if AllBoardsApproved then SaveRevision('approved', RootEvt)
          else SaveRevision('published', RootEvt);
          if FHeadlessError <> '' then
          begin
            StageFail(FHeadlessError);
            Exit;
          end;
          NewRev := FCurrentRevId;
        end;
        StageOk(NewRev, '');
      end
      else
        Lines.Add('- ' + App + ': estagio nao automatizado; abra o ' + App + '.');
    end;
    Result := True;
  finally
    Summary := Lines.Text;
    Lines.Free;
    Data.Free;
  end;
end;

function RunMBoardHeadlessResume(const Args: TMMLaunchArgs): Integer;
var
  F: TMboardMainForm;
  Summary: string;
begin
  if (Args.Production = '') or (Args.ResumeTxId = '') then
  begin
    WriteCliLine('Uso headless: mboard --production <pasta> --headless --resume-transaction <tx>');
    Exit(EXIT_INVALID_ARGS);
  end;
  GMBoardHeadless := True;
  F := TMboardMainForm.Create(nil);
  try
    if not F.FProd.Loaded then
    begin
      WriteCliLine('[ERRO] Producao ou projeto do MBoard nao encontrado.');
      Exit(EXIT_NOT_FOUND);
    end;
    if F.ContinueCascade(Args.ResumeTxId, Summary) then
      Result := EXIT_OK
    else
      Result := EXIT_EVENT_RETRYABLE;
    WriteCliLine(Summary);
    AppendJsonLogLine(F.FProd.RootDir, 'MBoard', 'info',
      'Retomada da transacao ' + Args.ResumeTxId + ': ' + StringReplace(Trim(Summary), LineEnding, ' | ', [rfReplaceAll]));
  finally
    F.Free;
  end;
end;

procedure TMboardMainForm.OnBoardsGridSelection(Sender: TObject; aCol, aRow: Integer);
begin
  RefreshSelectedBoard(aRow);
end;

end.
